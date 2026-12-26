begin;
create or replace function public.list_goods_receipt_candidates()
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_result jsonb;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.receipts.record',null) then raise exception 'You do not have permission to record goods receipts' using errcode='42501'; end if;
 select jsonb_build_object(
  'warehouses',coalesce((select jsonb_agg(jsonb_build_object('warehouse_id',w.warehouse_id,'warehouse_code',w.warehouse_code,'warehouse_name',w.warehouse_name) order by w.warehouse_name) from logistics.warehouses w where w.warehouse_status='ACTIVE'),'[]'::jsonb),
  'locations',coalesce((select jsonb_agg(jsonb_build_object('storage_location_id',sl.storage_location_id,'warehouse_id',z.warehouse_id,'location_code',sl.location_code,'location_name',sl.location_name) order by sl.location_code) from logistics.storage_locations sl join logistics.warehouse_zones z on z.warehouse_zone_id=sl.warehouse_zone_id where sl.location_status='ACTIVE' and z.zone_status='ACTIVE'),'[]'::jsonb),
  'orders',coalesce((select jsonb_agg(jsonb_build_object(
   'purchase_order_id',po.purchase_order_id,'purchase_order_number',po.purchase_order_number,
   'supplier_organisation_id',po.supplier_organisation_id,'supplier_name',coalesce(o.trading_name,o.legal_name),
   'currency_code',po.currency_code,'order_status',po.order_status,
   'lines',coalesce((select jsonb_agg(jsonb_build_object(
    'purchase_order_line_id',l.purchase_order_line_id,'line_number',l.line_number,
    'product_id',l.product_id,'description_snapshot',l.description_snapshot,
    'ordered_quantity',l.ordered_quantity,'received_quantity',coalesce((select sum(grl.received_quantity) from procurement.goods_receipt_lines grl join procurement.goods_receipts gr on gr.goods_receipt_id=grl.goods_receipt_id where grl.purchase_order_line_id=l.purchase_order_line_id and gr.receipt_status<>'CANCELLED'),0),
    'remaining_quantity',greatest(l.ordered_quantity-coalesce((select sum(grl.received_quantity) from procurement.goods_receipt_lines grl join procurement.goods_receipts gr on gr.goods_receipt_id=grl.goods_receipt_id where grl.purchase_order_line_id=l.purchase_order_line_id and gr.receipt_status<>'CANCELLED'),0),0),
    'unit_id',l.unit_id,'unit_name',u.unit_name
   ) order by l.line_number) from procurement.purchase_order_lines l join core.measurement_units u on u.unit_id=l.unit_id where l.purchase_order_id=po.purchase_order_id and l.ordered_quantity>coalesce((select sum(grl.received_quantity) from procurement.goods_receipt_lines grl join procurement.goods_receipts gr on gr.goods_receipt_id=grl.goods_receipt_id where grl.purchase_order_line_id=l.purchase_order_line_id and gr.receipt_status<>'CANCELLED'),0))),'[]'::jsonb)
  ) order by po.order_date desc)
  from procurement.purchase_orders po join org.organisations o on o.organisation_id=po.supplier_organisation_id
  where po.order_status in ('APPROVED','ISSUED','PARTIALLY_RECEIVED')
   and exists(select 1 from procurement.purchase_order_lines l where l.purchase_order_id=po.purchase_order_id and l.ordered_quantity>coalesce((select sum(grl.received_quantity) from procurement.goods_receipt_lines grl join procurement.goods_receipts gr on gr.goods_receipt_id=grl.goods_receipt_id where grl.purchase_order_line_id=l.purchase_order_line_id and gr.receipt_status<>'CANCELLED'),0))
  ),'[]'::jsonb)
 ) into v_result;
 return v_result;
end;$function$;
revoke all on function public.list_goods_receipt_candidates() from public,anon;
grant execute on function public.list_goods_receipt_candidates() to authenticated;
comment on function public.list_goods_receipt_candidates() is 'Lists eligible approved/issued PO balances and active receiving sites for the authenticated receiving officer.';
commit;