begin;
create or replace function public.create_ready_dispatch(p_stock_reservation_id uuid,p_lines jsonb,p_driver_name varchar,p_driver_phone varchar,p_vehicle_registration varchar,p_carrier_name varchar,p_tracking_reference varchar,p_planned_dispatch_at timestamptz)
returns uuid language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_res inventory.stock_reservations%rowtype;v_id uuid:=gen_random_uuid();v_line jsonb;v_alloc inventory.stock_reservation_allocations%rowtype;v_qty numeric;v_no integer:=0;v_allocation_id uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('logistics.dispatches.create',null) then raise exception 'Dispatch creation permission required' using errcode='42501'; end if;
 if nullif(btrim(p_driver_name),'') is null or nullif(btrim(p_driver_phone),'') is null or nullif(btrim(p_vehicle_registration),'') is null or p_planned_dispatch_at is null then raise exception 'Driver, phone, vehicle and planned dispatch time are required'; end if;
 if jsonb_typeof(p_lines)<>'array' or jsonb_array_length(p_lines)=0 then raise exception 'At least one reserved allocation is required'; end if;
 if exists(select 1 from (select value->>'stock_reservation_allocation_id' id,count(*) c from jsonb_array_elements(p_lines) group by value->>'stock_reservation_allocation_id') x where x.c>1) then raise exception 'A reservation allocation may only be selected once'; end if;
 select * into v_res from inventory.stock_reservations where stock_reservation_id=p_stock_reservation_id for update;
 if not found or v_res.reservation_status not in ('ACTIVE','PARTIALLY_RELEASED') then raise exception 'An active stock reservation is required'; end if;
 if not exists(select 1 from sales.sales_orders so where so.sales_order_id=v_res.sales_order_id and so.order_status='CONFIRMED') then raise exception 'Dispatch requires a confirmed sales order'; end if;
 for v_line in select value from jsonb_array_elements(p_lines) loop
  v_allocation_id:=(v_line->>'stock_reservation_allocation_id')::uuid;
  if exists(select 1 from logistics.dispatch_lines dl join logistics.dispatches d on d.dispatch_id=dl.dispatch_id where dl.stock_reservation_allocation_id=v_allocation_id and d.dispatch_status='READY') then
   raise exception 'A ready dispatch already exists for reservation allocation %',v_allocation_id;
  end if;
 end loop;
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
revoke all on function public.create_ready_dispatch(uuid,jsonb,varchar,varchar,varchar,varchar,varchar,timestamptz) from public,anon;
grant execute on function public.create_ready_dispatch(uuid,jsonb,varchar,varchar,varchar,varchar,varchar,timestamptz) to authenticated;
comment on function public.create_ready_dispatch(uuid,jsonb,varchar,varchar,varchar,varchar,varchar,timestamptz) is 'Creates a READY dispatch from active reservation allocations and prevents duplicate unposted dispatches for the same allocation.';
commit;