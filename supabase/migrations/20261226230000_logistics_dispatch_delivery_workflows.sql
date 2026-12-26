begin;
create or replace function public.list_logistics_dispatch_candidates()
returns jsonb language plpgsql stable security definer set search_path=''
as $f$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('logistics.dispatches.create',null) then raise exception 'Dispatch creation permission required' using errcode='42501'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object(
  'stock_reservation_id',r.stock_reservation_id,'reservation_number',r.reservation_number,
  'sales_order_id',r.sales_order_id,'sales_order_number',so.sales_order_number,
  'customer_name',coalesce(o.trading_name,o.legal_name),'warehouse_id',r.warehouse_id,'warehouse_name',w.warehouse_name,
  'allocations',(select coalesce(jsonb_agg(jsonb_build_object(
   'stock_reservation_allocation_id',a.stock_reservation_allocation_id,'sales_order_line_id',a.sales_order_line_id,
   'description_snapshot',l.description_snapshot,'lot_code',lot.lot_code,'allocated_quantity',a.allocated_quantity,
   'consumed_quantity',a.consumed_quantity,'released_quantity',a.released_quantity,
   'remaining_quantity',a.allocated_quantity-a.consumed_quantity-a.released_quantity
  ) order by l.line_no,lot.expiry_date nulls last,lot.received_date)
  from inventory.stock_reservation_allocations a join sales.sales_order_lines l on l.sales_order_line_id=a.sales_order_line_id
  join inventory.inventory_lots lot on lot.inventory_lot_id=a.inventory_lot_id
  where a.stock_reservation_id=r.stock_reservation_id and a.allocated_quantity>a.consumed_quantity+a.released_quantity),'[]'::jsonb)
 ) order by r.reserved_at) from inventory.stock_reservations r
 join sales.sales_orders so on so.sales_order_id=r.sales_order_id
 join org.organisations o on o.organisation_id=so.organisation_id
 join logistics.warehouses w on w.warehouse_id=r.warehouse_id
 where r.reservation_status in ('ACTIVE','PARTIALLY_RELEASED') and so.order_status='CONFIRMED'
 and exists(select 1 from inventory.stock_reservation_allocations a where a.stock_reservation_id=r.stock_reservation_id and a.allocated_quantity>a.consumed_quantity+a.released_quantity)
 ),'[]'::jsonb);
end;$f$;

create or replace function public.create_ready_dispatch(p_stock_reservation_id uuid,p_lines jsonb,p_driver_name varchar,p_driver_phone varchar,p_vehicle_registration varchar,p_carrier_name varchar,p_tracking_reference varchar,p_planned_dispatch_at timestamptz)
returns uuid language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_res inventory.stock_reservations%rowtype;v_id uuid:=gen_random_uuid();v_line jsonb;v_alloc inventory.stock_reservation_allocations%rowtype;v_qty numeric;v_no integer:=0;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('logistics.dispatches.create',null) then raise exception 'Dispatch creation permission required' using errcode='42501'; end if;
 if nullif(btrim(p_driver_name),'') is null or nullif(btrim(p_driver_phone),'') is null or nullif(btrim(p_vehicle_registration),'') is null or p_planned_dispatch_at is null then raise exception 'Driver, phone, vehicle and planned dispatch time are required'; end if;
 if jsonb_typeof(p_lines)<>'array' or jsonb_array_length(p_lines)=0 then raise exception 'At least one reserved allocation is required'; end if;
 if exists(select 1 from (select value->>'stock_reservation_allocation_id' id,count(*) c from jsonb_array_elements(p_lines) group by value->>'stock_reservation_allocation_id') x where x.c>1) then raise exception 'A reservation allocation may only be selected once'; end if;
 select * into v_res from inventory.stock_reservations where stock_reservation_id=p_stock_reservation_id for update;
 if not found or v_res.reservation_status not in ('ACTIVE','PARTIALLY_RELEASED') then raise exception 'An active stock reservation is required'; end if;
 if not exists(select 1 from sales.sales_orders so where so.sales_order_id=v_res.sales_order_id and so.order_status='CONFIRMED') then raise exception 'Dispatch requires a confirmed sales order'; end if;
 insert into logistics.dispatches(dispatch_id,dispatch_number,sales_order_id,warehouse_id,dispatch_status,carrier_name,driver_name,driver_phone,vehicle_registration,tracking_reference,planned_dispatch_at,created_by)
 values(v_id,'DSP-'||to_char(clock_timestamp(),'YYYYMMDD')||'-'||upper(substr(replace(v_id::text,'-',''),1,8)),v_res.sales_order_id,v_res.warehouse_id,'DRAFT',nullif(btrim(p_carrier_name),''),btrim(p_driver_name),btrim(p_driver_phone),upper(btrim(p_vehicle_registration)),nullif(btrim(p_tracking_reference),''),p_planned_dispatch_at,v_user);
 for v_line in select value from jsonb_array_elements(p_lines) loop
  select * into v_alloc from inventory.stock_reservation_allocations where stock_reservation_allocation_id=(v_line->>'stock_reservation_allocation_id')::uuid and stock_reservation_id=p_stock_reservation_id for update;
  if not found then raise exception 'Selected allocation does not belong to selected reservation'; end if;
  v_qty:=(v_line->>'dispatch_quantity')::numeric;
  if v_qty is null or v_qty<=0 or v_qty>v_alloc.allocated_quantity-v_alloc.consumed_quantity-v_alloc.released_quantity then raise exception 'Dispatch quantity exceeds remaining reserved allocation'; end if;
  v_no:=v_no+1;
  insert into logistics.dispatch_lines(dispatch_id,line_number,sales_order_line_id,stock_reservation_allocation_id,dispatch_quantity)
  values(v_id,v_no,v_alloc.sales_order_line_id,v_alloc.stock_reservation_allocation_id,v_qty);
 end loop;
 update logistics.dispatches set dispatch_status='READY' where dispatch_id=v_id;
 insert into logistics.dispatch_events(dispatch_id,event_type,actor_id,reason,event_data)
 values(v_id,'DISPATCH_READY',v_user,'Dispatch prepared from reserved stock',jsonb_build_object('reservation_id',p_stock_reservation_id,'line_count',v_no));
 return v_id;
end;$f$;

create or replace function public.post_warehouse_dispatch(p_dispatch_id uuid,p_idempotency_key uuid)
returns uuid language plpgsql security definer set search_path=''
as $f$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('logistics.dispatches.post',null) or not public.has_permission('inventory.movements.post',null) then raise exception 'Dispatch and inventory posting permissions required' using errcode='42501'; end if;
 return logistics.post_warehouse_dispatch(p_dispatch_id,p_idempotency_key,auth.uid());
end;$f$;

create or replace function public.list_logistics_delivery_candidates()
returns jsonb language plpgsql stable security definer set search_path=''
as $f$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('logistics.deliveries.confirm',null) then raise exception 'Delivery confirmation permission required' using errcode='42501'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object(
  'dispatch_id',d.dispatch_id,'dispatch_number',d.dispatch_number,'sales_order_number',so.sales_order_number,
  'customer_name',coalesce(o.trading_name,o.legal_name),'driver_name',d.driver_name,'vehicle_registration',d.vehicle_registration,
  'lines',(select coalesce(jsonb_agg(jsonb_build_object(
   'dispatch_line_id',dl.dispatch_line_id,'description_snapshot',sol.description_snapshot,'dispatch_quantity',dl.dispatch_quantity,
   'already_recorded_quantity',coalesce((select sum(x.accepted_quantity+x.rejected_quantity+x.disputed_quantity) from logistics.delivery_line_results x where x.dispatch_line_id=dl.dispatch_line_id),0),
   'remaining_quantity',greatest(dl.dispatch_quantity-coalesce((select sum(x.accepted_quantity+x.rejected_quantity+x.disputed_quantity) from logistics.delivery_line_results x where x.dispatch_line_id=dl.dispatch_line_id),0),0)
  ) order by dl.line_number) from logistics.dispatch_lines dl join sales.sales_order_lines sol on sol.sales_order_line_id=dl.sales_order_line_id
   where dl.dispatch_id=d.dispatch_id and dl.dispatch_quantity>coalesce((select sum(x.accepted_quantity+x.rejected_quantity+x.disputed_quantity) from logistics.delivery_line_results x where x.dispatch_line_id=dl.dispatch_line_id),0))
 ) order by d.dispatched_at) from logistics.dispatches d
 join sales.sales_orders so on so.sales_order_id=d.sales_order_id
 join org.organisations o on o.organisation_id=so.organisation_id
 where d.dispatch_status='DISPATCHED' and exists(select 1 from logistics.dispatch_lines dl where dl.dispatch_id=d.dispatch_id
  and dl.dispatch_quantity>coalesce((select sum(x.accepted_quantity+x.rejected_quantity+x.disputed_quantity) from logistics.delivery_line_results x where x.dispatch_line_id=dl.dispatch_line_id),0))
 ),'[]'::jsonb);
end;$f$;

create or replace function public.confirm_customer_delivery(p_dispatch_id uuid,p_idempotency_key uuid,p_delivery_number varchar,p_results jsonb,p_received_by_name varchar,p_receiver_role varchar,p_proof_reference text,p_notes text)
returns uuid language plpgsql security definer set search_path=''
as $f$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('logistics.deliveries.confirm',null) then raise exception 'Delivery confirmation permission required' using errcode='42501'; end if;
 return logistics.confirm_customer_delivery(p_dispatch_id,p_idempotency_key,p_delivery_number,p_results,auth.uid(),p_received_by_name,p_receiver_role,p_proof_reference,p_notes);
end;$f$;

revoke all on function public.list_logistics_dispatch_candidates() from public,anon;
revoke all on function public.create_ready_dispatch(uuid,jsonb,varchar,varchar,varchar,varchar,varchar,timestamptz) from public,anon;
revoke all on function public.post_warehouse_dispatch(uuid,uuid) from public,anon;
revoke all on function public.list_logistics_delivery_candidates() from public,anon;
revoke all on function public.confirm_customer_delivery(uuid,uuid,varchar,jsonb,varchar,varchar,text,text) from public,anon;
grant execute on function public.list_logistics_dispatch_candidates() to authenticated;
grant execute on function public.create_ready_dispatch(uuid,jsonb,varchar,varchar,varchar,varchar,varchar,timestamptz) to authenticated;
grant execute on function public.post_warehouse_dispatch(uuid,uuid) to authenticated;
grant execute on function public.list_logistics_delivery_candidates() to authenticated;
grant execute on function public.confirm_customer_delivery(uuid,uuid,varchar,jsonb,varchar,varchar,text,text) to authenticated;
commit;