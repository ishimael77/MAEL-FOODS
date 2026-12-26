begin;
create or replace function public.list_inventory_adjustment_requests()
returns jsonb language plpgsql stable security definer set search_path=''
as $f$
declare v_result jsonb;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not (public.has_permission('inventory.stock.read',null) or public.has_permission('inventory.stock.adjust',null)
  or public.has_permission('inventory.adjustments.approve',null) or public.has_permission('inventory.adjustments.post',null)) then
  raise exception 'Inventory adjustment read permission required' using errcode='42501';
 end if;
 select coalesce(jsonb_agg(jsonb_build_object(
  'stock_adjustment_request_id',r.stock_adjustment_request_id,'request_number',r.request_number,
  'stock_scope_id',r.stock_scope_id,'inventory_lot_id',r.inventory_lot_id,
  'product_name',p.product_name,'warehouse_name',w.warehouse_name,'lot_code',l.lot_code,
  'adjustment_direction',r.adjustment_direction,'adjustment_quantity',r.adjustment_quantity,
  'reason_code',r.reason_code,'justification',r.justification,'request_status',r.request_status,
  'requested_by',r.requested_by,'requested_at',r.requested_at,'approved_by',r.approved_by,'approved_at',r.approved_at,
  'inventory_movement_id',r.inventory_movement_id,'posted_by',r.posted_by,'posted_at',r.posted_at
 ) order by r.requested_at desc),'[]'::jsonb) into v_result
 from inventory.stock_adjustment_requests r
 join inventory.stock_scopes s on s.stock_scope_id=r.stock_scope_id
 join catalog.products p on p.product_id=s.product_id
 join logistics.warehouses w on w.warehouse_id=s.warehouse_id
 left join inventory.inventory_lots l on l.inventory_lot_id=r.inventory_lot_id;
 return v_result;
end;$f$;

create or replace function public.list_inventory_adjustment_locations(p_stock_adjustment_request_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $f$
declare v_warehouse uuid;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('inventory.adjustments.post',null) then raise exception 'Stock adjustment posting permission required' using errcode='42501'; end if;
 select s.warehouse_id into v_warehouse from inventory.stock_adjustment_requests r
 join inventory.stock_scopes s on s.stock_scope_id=r.stock_scope_id
 where r.stock_adjustment_request_id=p_stock_adjustment_request_id and r.request_status='APPROVED';
 if v_warehouse is null then raise exception 'Approved stock adjustment request not found'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object('storage_location_id',l.storage_location_id,'location_code',l.location_code,'location_name',l.location_name,'zone_name',z.zone_name) order by z.zone_code,l.location_code)
  from logistics.storage_locations l join logistics.warehouse_zones z on z.warehouse_zone_id=l.warehouse_zone_id
  where z.warehouse_id=v_warehouse and z.zone_status='ACTIVE' and l.location_status='ACTIVE'),'[]'::jsonb);
end;$f$;
revoke all on function public.list_inventory_adjustment_requests() from public,anon;
revoke all on function public.list_inventory_adjustment_locations(uuid) from public,anon;
grant execute on function public.list_inventory_adjustment_requests() to authenticated;
grant execute on function public.list_inventory_adjustment_locations(uuid) to authenticated;
commit;