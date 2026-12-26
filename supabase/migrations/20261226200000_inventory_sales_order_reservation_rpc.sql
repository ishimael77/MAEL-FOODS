begin;
create or replace function public.list_inventory_reservation_candidates()
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_result jsonb;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('inventory.stock.reserve',null) or not public.has_permission('sales.orders.read',null) then
  raise exception 'Inventory reservation and sales order read permissions are required' using errcode='42501';
 end if;
 select jsonb_build_object(
  'warehouses',coalesce((select jsonb_agg(jsonb_build_object('warehouse_id',w.warehouse_id,'warehouse_code',w.warehouse_code,'warehouse_name',w.warehouse_name) order by w.warehouse_name) from logistics.warehouses w where w.warehouse_status='ACTIVE'),'[]'::jsonb),
  'orders',coalesce((select jsonb_agg(jsonb_build_object(
   'sales_order_id',so.sales_order_id,'sales_order_number',so.sales_order_number,
   'customer_name',coalesce(o.trading_name,o.legal_name),'order_date',so.order_date,
   'credit_status_snapshot',so.credit_status_snapshot,'currency_code',so.currency_code,
   'lines',coalesce((select jsonb_agg(jsonb_build_object(
    'sales_order_line_id',l.sales_order_line_id,'product_id',l.product_id,
    'description_snapshot',l.description_snapshot,'ordered_quantity',l.ordered_quantity
   ) order by l.line_no) from sales.sales_order_lines l where l.sales_order_id=so.sales_order_id),'[]'::jsonb)
  ) order by so.order_date,so.sales_order_number)
  from sales.sales_orders so join org.organisations o on o.organisation_id=so.organisation_id
  where so.order_status='CONFIRMED' and so.credit_status_snapshot in ('WITHIN_LIMIT','EXCEPTION_APPROVED')
   and not exists(select 1 from inventory.stock_reservations r where r.sales_order_id=so.sales_order_id and r.reservation_status in ('ACTIVE','PARTIALLY_RELEASED'))
  ),'[]'::jsonb)
 ) into v_result;
 return v_result;
end;$function$;

create or replace function public.reserve_sales_order_stock(p_sales_order_id uuid,p_warehouse_id uuid,p_idempotency_key uuid)
returns uuid language plpgsql security definer set search_path=''
as $function$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('inventory.stock.reserve',null) or not public.has_permission('sales.orders.read',null) then
  raise exception 'Inventory reservation and sales order read permissions are required' using errcode='42501';
 end if;
 return inventory.reserve_sales_order_stock(p_sales_order_id,p_warehouse_id,p_idempotency_key,auth.uid());
end;$function$;
revoke all on function public.list_inventory_reservation_candidates() from public,anon;
revoke all on function public.reserve_sales_order_stock(uuid,uuid,uuid) from public,anon;
grant execute on function public.list_inventory_reservation_candidates() to authenticated;
grant execute on function public.reserve_sales_order_stock(uuid,uuid,uuid) to authenticated;
comment on function public.list_inventory_reservation_candidates() is 'Lists only confirmed, credit-eligible, unreserved sales orders for stock reservation.';
comment on function public.reserve_sales_order_stock(uuid,uuid,uuid) is 'Creates an idempotent FEFO reservation for a confirmed, credit-eligible sales order; actor is derived from auth.uid().';
commit;