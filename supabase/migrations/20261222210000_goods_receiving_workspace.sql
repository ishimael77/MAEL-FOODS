
alter table procurement.goods_receipts
 add column if not exists idempotency_key uuid,
 add column if not exists request_fingerprint text;
create unique index if not exists goods_receipts_idempotency_key_uq
 on procurement.goods_receipts(idempotency_key) where idempotency_key is not null;
create unique index if not exists goods_receipt_lines_po_line_once_uq
 on procurement.goods_receipt_lines(goods_receipt_id,purchase_order_line_id);

create or replace function public.list_receiving_workspace()
returns jsonb language sql security definer set search_path=''
as $$
 select case when auth.uid() is not null and exists(
  select 1 from public.current_user_permissions(null::uuid)
  where permission_code in ('procurement.receipts.read','procurement.receipts.record')
 ) then jsonb_build_object(
  'purchase_orders',coalesce((select jsonb_agg(jsonb_build_object(
   'purchase_order_id',po.purchase_order_id,'purchase_order_number',po.purchase_order_number,
   'supplier_organisation_id',po.supplier_organisation_id,'order_status',po.order_status)
   order by po.order_date desc,po.purchase_order_number)
   from procurement.purchase_orders po
   where po.order_status in ('APPROVED','ISSUED','PARTIALLY_RECEIVED')),'[]'::jsonb),
  'purchase_order_lines',coalesce((select jsonb_agg(jsonb_build_object(
   'purchase_order_id',pol.purchase_order_id,'purchase_order_line_id',pol.purchase_order_line_id,
   'product_id',pol.product_id,'product_variant_id',pol.product_variant_id,
   'description',pol.description_snapshot,'ordered_quantity',pol.ordered_quantity,'unit_id',pol.unit_id,
   'received_quantity',coalesce((select sum(l.received_quantity) from procurement.goods_receipt_lines l
    join procurement.goods_receipts h on h.goods_receipt_id=l.goods_receipt_id
    where l.purchase_order_line_id=pol.purchase_order_line_id and h.receipt_status<>'CANCELLED'),0),
   'remaining_quantity',greatest(0,pol.ordered_quantity-coalesce((select sum(l.received_quantity)
    from procurement.goods_receipt_lines l join procurement.goods_receipts h
     on h.goods_receipt_id=l.goods_receipt_id
    where l.purchase_order_line_id=pol.purchase_order_line_id and h.receipt_status<>'CANCELLED'),0))
  ) order by pol.purchase_order_id,pol.line_number)
  from procurement.purchase_order_lines pol join procurement.purchase_orders po
   on po.purchase_order_id=pol.purchase_order_id
  where po.order_status in ('APPROVED','ISSUED','PARTIALLY_RECEIVED')
   and pol.ordered_quantity>coalesce((select sum(l.received_quantity)
    from procurement.goods_receipt_lines l join procurement.goods_receipts h
     on h.goods_receipt_id=l.goods_receipt_id
    where l.purchase_order_line_id=pol.purchase_order_line_id and h.receipt_status<>'CANCELLED'),0)
  ),'[]'::jsonb),
  'warehouses',coalesce((select jsonb_agg(jsonb_build_object('warehouse_id',w.warehouse_id,
   'warehouse_code',w.warehouse_code,'warehouse_name',w.warehouse_name) order by w.warehouse_name)
   from logistics.warehouses w where w.warehouse_status='ACTIVE'),'[]'::jsonb),
  'storage_locations',coalesce((select jsonb_agg(jsonb_build_object('storage_location_id',sl.storage_location_id,
   'warehouse_id',z.warehouse_id,'location_code',sl.location_code,'location_name',sl.location_name)
   order by sl.location_code)
   from logistics.storage_locations sl join logistics.warehouse_zones z
    on z.warehouse_zone_id=sl.warehouse_zone_id
   where sl.location_status='ACTIVE' and z.zone_status='ACTIVE'),'[]'::jsonb),
  'receipts',coalesce((select jsonb_agg(jsonb_build_object('goods_receipt_id',h.goods_receipt_id,
   'goods_receipt_number',h.goods_receipt_number,'purchase_order_number',po.purchase_order_number,
   'receipt_status',h.receipt_status,'received_at',h.received_at,
   'delivery_note_reference',h.delivery_note_reference,
   'line_count',(select count(*) from procurement.goods_receipt_lines l where l.goods_receipt_id=h.goods_receipt_id))
   order by h.received_at desc)
   from procurement.goods_receipts h join procurement.purchase_orders po
    on po.purchase_order_id=h.purchase_order_id
   where h.receipt_status<>'CANCELLED'),'[]'::jsonb)
 ) else null end;
$$;

create or replace function public.create_goods_receipt(
 p_purchase_order_id uuid,p_warehouse_id uuid,p_storage_location_id uuid,
 p_lines jsonb,p_delivery_note_reference text default null,
 p_supplier_delivery_reference text default null,p_notes text default null,
 p_idempotency_key uuid default null
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare
 v_user uuid:=auth.uid(); v_po procurement.purchase_orders%rowtype;
 v_wh logistics.warehouses%rowtype; v_loc logistics.storage_locations%rowtype;
 v_receipt_id uuid; v_receipt_no text; v_fingerprint text;
 v_item jsonb; v_pol procurement.purchase_order_lines%rowtype;
 v_qty numeric(20,6); v_received numeric(20,6); v_count integer:=0;
 v_existing procurement.goods_receipts%rowtype;
begin
 if v_user is null then raise exception 'Authentication required'; end if;
 if not exists(select 1 from public.current_user_permissions(null::uuid)
  where permission_code='procurement.receipts.record') then
  raise exception 'Missing goods receipt record permission';
 end if;
 if p_idempotency_key is null then raise exception 'Idempotency key is required'; end if;
 if jsonb_typeof(p_lines)<>'array' or jsonb_array_length(p_lines)=0 then
  raise exception 'At least one receipt line is required';
 end if;
 v_fingerprint:=md5(concat_ws('|',p_purchase_order_id,p_warehouse_id,p_storage_location_id,
  p_lines::text,coalesce(p_delivery_note_reference,''),coalesce(p_supplier_delivery_reference,'')));
 perform pg_advisory_xact_lock(hashtextextended(p_idempotency_key::text,0));
 select * into v_existing from procurement.goods_receipts where idempotency_key=p_idempotency_key;
 if found then
  if v_existing.request_fingerprint<>v_fingerprint then raise exception 'Idempotency key reused with different receipt data'; end if;
  return jsonb_build_object('goods_receipt_id',v_existing.goods_receipt_id,
   'goods_receipt_number',v_existing.goods_receipt_number,'receipt_status',v_existing.receipt_status);
 end if;
 select * into v_po from procurement.purchase_orders where purchase_order_id=p_purchase_order_id for update;
 if not found or v_po.order_status not in ('APPROVED','ISSUED','PARTIALLY_RECEIVED') then
  raise exception 'Only approved and issued purchase orders can be received';
 end if;
 select * into v_wh from logistics.warehouses where warehouse_id=p_warehouse_id and warehouse_status='ACTIVE';
 if not found then raise exception 'Select an active receiving warehouse'; end if;
 select sl.* into v_loc from logistics.storage_locations sl
 join logistics.warehouse_zones z on z.warehouse_zone_id=sl.warehouse_zone_id
 where sl.storage_location_id=p_storage_location_id and sl.location_status='ACTIVE'
  and z.warehouse_id=p_warehouse_id and z.zone_status='ACTIVE';
 if not found then raise exception 'Storage location must be active in the receiving warehouse'; end if;
 for v_item in select value from jsonb_array_elements(p_lines) loop
  v_count:=v_count+1;
  select * into v_pol from procurement.purchase_order_lines
   where purchase_order_line_id=(v_item->>'purchase_order_line_id')::uuid
    and purchase_order_id=p_purchase_order_id for update;
  if not found then raise exception 'Receipt line does not belong to this purchase order'; end if;
  v_qty:=(v_item->>'received_quantity')::numeric;
  if v_qty is null or v_qty<=0 then raise exception 'Received quantity must be positive'; end if;
  select coalesce(sum(l.received_quantity),0) into v_received
   from procurement.goods_receipt_lines l join procurement.goods_receipts h
    on h.goods_receipt_id=l.goods_receipt_id
   where l.purchase_order_line_id=v_pol.purchase_order_line_id and h.receipt_status<>'CANCELLED';
  if v_received+v_qty>v_pol.ordered_quantity then
   raise exception 'Receipt quantity exceeds remaining quantity on PO line %',v_pol.line_number;
  end if;
  if nullif(v_item->>'expiry_date','') is not null and nullif(v_item->>'manufacture_date','') is not null
   and (v_item->>'expiry_date')::date<(v_item->>'manufacture_date')::date then
   raise exception 'Expiry date cannot precede manufacture date';
  end if;
 end loop;
 v_receipt_id:=gen_random_uuid();
 v_receipt_no:='GR-'||to_char(clock_timestamp(),'YYYYMMDD')||'-'||upper(substr(replace(v_receipt_id::text,'-',''),1,8));
 insert into procurement.goods_receipts(goods_receipt_id,goods_receipt_number,purchase_order_id,
  supplier_organisation_id,delivery_note_reference,supplier_delivery_reference,received_at,
  receiving_site_snapshot,receipt_status,received_by,notes,idempotency_key,request_fingerprint)
 values(v_receipt_id,v_receipt_no,p_purchase_order_id,v_po.supplier_organisation_id,
  nullif(btrim(p_delivery_note_reference),''),nullif(btrim(p_supplier_delivery_reference),''),now(),
  jsonb_build_object('warehouse_id',v_wh.warehouse_id,'warehouse_code',v_wh.warehouse_code,
   'warehouse_name',v_wh.warehouse_name,'storage_location_id',v_loc.storage_location_id,
   'storage_location_code',v_loc.location_code,'storage_location_name',v_loc.location_name),
  'RECEIVED',v_user,nullif(btrim(p_notes),''),p_idempotency_key,v_fingerprint);
 v_count:=0;
 for v_item in select value from jsonb_array_elements(p_lines) loop
  v_count:=v_count+1;
  select * into v_pol from procurement.purchase_order_lines
   where purchase_order_line_id=(v_item->>'purchase_order_line_id')::uuid;
  insert into procurement.goods_receipt_lines(goods_receipt_id,purchase_order_line_id,line_number,
   product_id,product_variant_id,received_quantity,unit_id,supplier_batch_reference,
   internal_lot_reference,manufacture_date,expiry_date,packaging_condition,line_status,description_snapshot)
  values(v_receipt_id,v_pol.purchase_order_line_id,v_count,v_pol.product_id,v_pol.product_variant_id,
   (v_item->>'received_quantity')::numeric,v_pol.unit_id,
   nullif(btrim(v_item->>'supplier_batch_reference'),''),nullif(btrim(v_item->>'internal_lot_reference'),''),
   nullif(v_item->>'manufacture_date','')::date,nullif(v_item->>'expiry_date','')::date,
   coalesce(nullif(v_item->>'packaging_condition',''),'NOT_ASSESSED'),
   'PENDING_INSPECTION',v_pol.description_snapshot);
 end loop;
 return jsonb_build_object('goods_receipt_id',v_receipt_id,'goods_receipt_number',v_receipt_no,
  'receipt_status','RECEIVED','line_count',v_count,
  'message','Receipt recorded. Goods remain pending quality inspection and are not available stock.');
end;
$$;
revoke all on function public.list_receiving_workspace() from public,anon;
revoke all on function public.create_goods_receipt(uuid,uuid,uuid,jsonb,text,text,text,uuid) from public,anon;
grant execute on function public.list_receiving_workspace() to authenticated;
grant execute on function public.create_goods_receipt(uuid,uuid,uuid,jsonb,text,text,text,uuid) to authenticated;
