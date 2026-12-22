-- Allocate all available saleable stock in FEFO order to the oldest eligible confirmed customer orders.
CREATE OR REPLACE FUNCTION inventory.allocate_released_lot_to_oldest_orders(p_inventory_lot_id uuid, p_storage_location_id uuid, p_quantity numeric, p_actor_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_lot inventory.inventory_lots%rowtype; v_scope inventory.stock_scopes%rowtype;
 v_balance inventory.lot_balances%rowtype; v_order record; v_res uuid;
 v_remaining numeric(20,6); v_available numeric(20,6); v_lot_available numeric(20,6); v_take numeric(20,6);
 v_allocated numeric(20,6):=0; v_line_count integer:=0;
begin
 if p_quantity is null or p_quantity<=0 or p_inventory_lot_id is null or p_storage_location_id is null or p_actor_id is null then raise exception 'Valid released stock allocation inputs are required'; end if;
 select * into v_lot from inventory.inventory_lots where inventory_lot_id=p_inventory_lot_id for update;
 if not found or v_lot.lot_status<>'AVAILABLE' or v_lot.quality_status not in('APPROVED','CONDITIONAL') or (v_lot.expiry_date is not null and v_lot.expiry_date<current_date) then
  return jsonb_build_object('allocated_quantity',0,'order_lines_touched',0,'reason','Lot is not eligible for allocation');
 end if;
 select * into v_scope from inventory.stock_scopes where product_id=v_lot.product_id and warehouse_id=v_lot.warehouse_id and product_variant_id is not distinct from v_lot.product_variant_id for update;
 if not found then raise exception 'Stock scope missing for released lot'; end if;
 select coalesce(sum(b.on_hand_quantity-b.reserved_quantity-b.quarantined_quantity),0) into v_available
 from inventory.lot_balances b join inventory.inventory_lots l on l.inventory_lot_id=b.inventory_lot_id
 join logistics.storage_locations sl on sl.storage_location_id=b.storage_location_id
 join logistics.warehouse_zones z on z.warehouse_zone_id=sl.warehouse_zone_id
 where l.product_id=v_lot.product_id and l.product_variant_id is not distinct from v_lot.product_variant_id
  and l.warehouse_id=v_lot.warehouse_id and l.lot_status='AVAILABLE' and l.quality_status in('APPROVED','CONDITIONAL')
  and (l.expiry_date is null or l.expiry_date>=current_date) and sl.location_status='ACTIVE' and z.zone_status='ACTIVE'
  and b.on_hand_quantity-b.reserved_quantity-b.quarantined_quantity>0;
 if v_available<=0 then return jsonb_build_object('allocated_quantity',0,'order_lines_touched',0,'reason','No unreserved saleable stock'); end if;
 for v_order in
  select so.sales_order_id,sol.sales_order_line_id,sol.ordered_quantity,
   coalesce((select sum(a.allocated_quantity-a.released_quantity) from inventory.stock_reservation_allocations a
    where a.sales_order_line_id=sol.sales_order_line_id and a.allocation_status<>'RELEASED'),0) already_committed
  from sales.sales_orders so join sales.sales_order_lines sol on sol.sales_order_id=so.sales_order_id
  where so.order_status='CONFIRMED' and so.credit_status_snapshot in('WITHIN_LIMIT','EXCEPTION_APPROVED')
   and sol.product_id=v_lot.product_id and sol.product_variant_id is not distinct from v_lot.product_variant_id
   and sol.ordered_quantity>coalesce((select sum(a.allocated_quantity-a.released_quantity) from inventory.stock_reservation_allocations a
    where a.sales_order_line_id=sol.sales_order_line_id and a.allocation_status<>'RELEASED'),0)
  order by so.order_date,so.confirmed_at nulls last,so.created_at,so.sales_order_number,sol.line_no
  for update of so,sol
 loop
  exit when v_available<=0;
  v_remaining:=greatest(0,v_order.ordered_quantity-v_order.already_committed);
  if v_remaining<=0 then continue; end if;
  select stock_reservation_id into v_res from inventory.stock_reservations
  where sales_order_id=v_order.sales_order_id and warehouse_id=v_lot.warehouse_id
   and reservation_status in('ACTIVE','PARTIALLY_RELEASED')
  order by reserved_at,stock_reservation_id limit 1 for update;
  if v_res is null then
   insert into inventory.stock_reservations(reservation_number,sales_order_id,warehouse_id,reservation_status,created_by)
   values('RSV-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,16)),v_order.sales_order_id,v_lot.warehouse_id,'ACTIVE',p_actor_id)
   returning stock_reservation_id into v_res;
  end if;
  for v_balance in
   select b.* from inventory.lot_balances b join inventory.inventory_lots l on l.inventory_lot_id=b.inventory_lot_id
   join logistics.storage_locations sl on sl.storage_location_id=b.storage_location_id
   join logistics.warehouse_zones z on z.warehouse_zone_id=sl.warehouse_zone_id
   where l.product_id=v_lot.product_id and l.product_variant_id is not distinct from v_lot.product_variant_id
    and l.warehouse_id=v_lot.warehouse_id and l.lot_status='AVAILABLE' and l.quality_status in('APPROVED','CONDITIONAL')
    and (l.expiry_date is null or l.expiry_date>=current_date) and sl.location_status='ACTIVE' and z.zone_status='ACTIVE'
    and b.on_hand_quantity-b.reserved_quantity-b.quarantined_quantity>0
   order by l.expiry_date nulls last,l.received_date,b.inventory_lot_id,b.storage_location_id
   for update of b
  loop
   exit when v_remaining<=0 or v_available<=0;
   v_lot_available:=v_balance.on_hand_quantity-v_balance.reserved_quantity-v_balance.quarantined_quantity;
   v_take:=least(v_remaining,v_available,v_lot_available);
   if v_take<=0 then continue; end if;
   insert into inventory.stock_reservation_allocations(stock_reservation_id,sales_order_line_id,stock_scope_id,inventory_lot_id,storage_location_id,allocated_quantity,consumed_quantity,released_quantity,allocation_status)
   values(v_res,v_order.sales_order_line_id,v_scope.stock_scope_id,v_balance.inventory_lot_id,v_balance.storage_location_id,v_take,0,0,'ACTIVE');
   update inventory.lot_balances set reserved_quantity=reserved_quantity+v_take,updated_at=now() where lot_balance_id=v_balance.lot_balance_id;
   update inventory.stock_scopes set reserved_quantity=reserved_quantity+v_take,updated_at=now() where stock_scope_id=v_scope.stock_scope_id;
   update inventory.stock_reservations set reservation_status='ACTIVE' where stock_reservation_id=v_res;
   v_remaining:=v_remaining-v_take; v_available:=v_available-v_take; v_allocated:=v_allocated+v_take;
  end loop;
  if v_remaining<v_order.ordered_quantity-v_order.already_committed then v_line_count:=v_line_count+1; end if;
  v_res:=null;
 end loop;
 return jsonb_build_object('allocated_quantity',v_allocated,'order_lines_touched',v_line_count,'warehouse_id',v_lot.warehouse_id,'product_id',v_lot.product_id);
end;$function$

revoke all on function inventory.allocate_released_lot_to_oldest_orders(uuid,uuid,numeric,uuid) from public,anon,authenticated;

CREATE OR REPLACE FUNCTION public.apply_authorised_quality_disposition(p_quality_disposition_id uuid, p_destination_storage_location_id uuid, p_idempotency_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_user uuid:=auth.uid(); v_d procurement.quality_dispositions%rowtype;
 v_il procurement.quality_inspection_lines%rowtype; v_qi procurement.quality_inspections%rowtype;
 v_gr procurement.goods_receipts%rowtype; v_grl procurement.goods_receipt_lines%rowtype; v_po procurement.purchase_order_lines%rowtype;
 v_wh uuid; v_quarantine_location uuid; v_dest_wh uuid; v_dest_status text;
 v_lot inventory.inventory_lots%rowtype; v_scope inventory.stock_scopes%rowtype;
 v_receipt_movement uuid; v_release_movement uuid; v_unit_cost numeric(20,4);
 v_existing procurement.quality_disposition_inventory_applications%rowtype; v_receipt_key uuid:=gen_random_uuid();
begin
 if v_user is null then raise exception 'Authentication required'; end if;
 if not exists(select 1 from public.current_user_permissions(null::uuid) where permission_code='inventory.movements.post') then raise exception 'Missing inventory movement posting permission'; end if;
 if p_idempotency_key is null or p_destination_storage_location_id is null then raise exception 'Destination location and idempotency key are required'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_quality_disposition_id::text,0));
 select * into v_d from procurement.quality_dispositions where quality_disposition_id=p_quality_disposition_id for update;
 if not found or v_d.disposition_status not in('AUTHORISED','APPLIED') then raise exception 'Only an authorised disposition can be applied'; end if;
 select * into v_existing from procurement.quality_disposition_inventory_applications where quality_disposition_id=p_quality_disposition_id;
 if found then
  if v_existing.idempotency_key<>p_idempotency_key then raise exception 'Disposition was already applied with another idempotency key'; end if;
  return jsonb_build_object('status','APPLIED','inventory_lot_id',v_existing.inventory_lot_id,'receipt_movement_id',v_existing.receipt_movement_id,'release_movement_id',v_existing.release_movement_id,'applied_quantity',v_existing.applied_quantity);
 end if;
 if v_d.disposition_type not in('ACCEPT','CONDITIONAL_ACCEPT') then raise exception 'Only accepted or conditionally accepted goods can be released to saleable stock'; end if;
 if v_d.authorised_by=v_user or v_d.recommended_by=v_user then raise exception 'Disposition authoriser and recommender cannot apply their own approval'; end if;
 select * into v_il from procurement.quality_inspection_lines where inspection_line_id=v_d.inspection_line_id;
 select * into v_qi from procurement.quality_inspections where quality_inspection_id=v_il.quality_inspection_id;
 if v_qi.review_status<>'APPROVED' or v_qi.inspection_status not in('SUBMITTED','REVIEWED') then raise exception 'Inspection must be independently reviewed and approved'; end if;
 if v_qi.inspector_id=v_user or v_qi.submitted_by=v_user or v_qi.reviewed_by=v_user then raise exception 'Inspector, submitter and reviewer cannot apply the stock release'; end if;
 select * into v_grl from procurement.goods_receipt_lines where goods_receipt_line_id=v_il.goods_receipt_line_id for update; perform pg_advisory_xact_lock(hashtextextended(v_grl.goods_receipt_line_id::text,0));
 select * into v_gr from procurement.goods_receipts where goods_receipt_id=v_grl.goods_receipt_id for update;
 v_wh:=(v_gr.receiving_site_snapshot->>'warehouse_id')::uuid; v_quarantine_location:=(v_gr.receiving_site_snapshot->>'storage_location_id')::uuid;
 if v_wh is null or v_quarantine_location is null then raise exception 'Receipt is missing its quarantine warehouse/location snapshot'; end if;
 select sl.location_status,z.warehouse_id into v_dest_status,v_dest_wh from logistics.storage_locations sl join logistics.warehouse_zones z on z.warehouse_zone_id=sl.warehouse_zone_id where sl.storage_location_id=p_destination_storage_location_id;
 if v_dest_status is distinct from 'ACTIVE' or v_dest_wh is distinct from v_wh or p_destination_storage_location_id=v_quarantine_location then raise exception 'Select a different active saleable location in the receipt warehouse'; end if;
 select * into v_po from procurement.purchase_order_lines where purchase_order_line_id=v_grl.purchase_order_line_id;
 v_unit_cost:=coalesce(v_po.unit_price,0)+case when coalesce(v_po.ordered_quantity,0)>0 then coalesce(v_po.freight_amount,0)/v_po.ordered_quantity else 0 end;
 select * into v_lot from inventory.inventory_lots where source_goods_receipt_line_id=v_grl.goods_receipt_line_id for update;
 if not found then
  insert into inventory.inventory_lots(lot_code,product_id,product_variant_id,warehouse_id,supplier_organisation_id,supplier_batch_reference,manufacture_date,received_date,expiry_date,lot_status,quality_status,source_goods_receipt_line_id)
  values(coalesce(nullif(v_grl.internal_lot_reference,''),nullif(v_grl.supplier_batch_reference,''),'LOT')||'-'||upper(substr(replace(v_grl.goods_receipt_line_id::text,'-',''),1,8)),v_grl.product_id,v_grl.product_variant_id,v_wh,v_gr.supplier_organisation_id,v_grl.supplier_batch_reference,v_grl.manufacture_date,v_gr.received_at::date,v_grl.expiry_date,'QUARANTINED','PENDING',v_grl.goods_receipt_line_id) returning * into v_lot;
 end if;
 select * into v_scope from inventory.stock_scopes where product_id=v_grl.product_id and warehouse_id=v_wh and product_variant_id is not distinct from v_grl.product_variant_id for update;
 if not found then
  insert into inventory.stock_scopes(product_id,warehouse_id,product_variant_id,base_unit_id) values(v_grl.product_id,v_wh,v_grl.product_variant_id,v_grl.unit_id) returning * into v_scope;
 end if;
 select inventory_movement_id into v_receipt_movement from inventory.inventory_movements where goods_receipt_id=v_gr.goods_receipt_id and movement_type='RECEIPT' and reference_note=('QUALITY-RECEIPT-LINE:'||v_grl.goods_receipt_line_id::text) limit 1;
 if v_receipt_movement is null then
  v_receipt_movement:=gen_random_uuid();
  insert into inventory.inventory_movements(inventory_movement_id,movement_number,movement_type,movement_status,movement_at,warehouse_id,goods_receipt_id,reference_note,reason,created_by)
  values(v_receipt_movement,'QCR-'||upper(substr(replace(v_receipt_movement::text,'-',''),1,12)),'RECEIPT','APPROVED',now(),v_wh,v_gr.goods_receipt_id,'QUALITY-RECEIPT-LINE:'||v_grl.goods_receipt_line_id::text,'Initial receipt posting into quarantine pending quality disposition',v_user);
  insert into inventory.inventory_movement_lines(inventory_movement_id,line_number,stock_scope_id,inventory_lot_id,to_storage_location_id,quantity,unit_cost,goods_receipt_line_id,reason)
  values(v_receipt_movement,1,v_scope.stock_scope_id,v_lot.inventory_lot_id,v_quarantine_location,v_grl.received_quantity,v_unit_cost,v_grl.goods_receipt_line_id,'Quarantine all received quantity pending approved disposition');
  perform inventory.post_inventory_movement(v_receipt_movement,v_receipt_key,v_user);
 end if;
 v_release_movement:=gen_random_uuid();
 insert into inventory.inventory_movements(inventory_movement_id,movement_number,movement_type,movement_status,movement_at,warehouse_id,goods_receipt_id,reference_note,reason,created_by)
 values(v_release_movement,'QRL-'||upper(substr(replace(v_release_movement::text,'-',''),1,12)),'RELEASE_QUARANTINE','APPROVED',now(),v_wh,v_gr.goods_receipt_id,'QUALITY-DISPOSITION:'||v_d.quality_disposition_id::text,'Release only the independently authorised accepted quantity from quarantine',v_user);
 insert into inventory.inventory_movement_lines(inventory_movement_id,line_number,stock_scope_id,inventory_lot_id,from_storage_location_id,to_storage_location_id,quantity,unit_cost,goods_receipt_line_id,reason)
 values(v_release_movement,1,v_scope.stock_scope_id,v_lot.inventory_lot_id,v_quarantine_location,p_destination_storage_location_id,v_d.disposition_quantity,v_unit_cost,v_grl.goods_receipt_line_id,v_d.disposition_reason);
 update inventory.inventory_lots set quality_status=case when v_d.disposition_type='CONDITIONAL_ACCEPT' then 'CONDITIONAL' else 'APPROVED' end where inventory_lot_id=v_lot.inventory_lot_id; perform inventory.post_inventory_movement(v_release_movement,p_idempotency_key,v_user); perform inventory.allocate_released_lot_to_oldest_orders(v_lot.inventory_lot_id,p_destination_storage_location_id,v_d.disposition_quantity,v_user);
 update inventory.inventory_lots set quality_status=case when v_d.disposition_type='CONDITIONAL_ACCEPT' then 'CONDITIONAL' else quality_status end where inventory_lot_id=v_lot.inventory_lot_id;
 insert into procurement.quality_disposition_inventory_applications(quality_disposition_id,inventory_lot_id,receipt_movement_id,release_movement_id,destination_storage_location_id,applied_quantity,idempotency_key,applied_by)
 values(p_quality_disposition_id,v_lot.inventory_lot_id,v_receipt_movement,v_release_movement,p_destination_storage_location_id,v_d.disposition_quantity,p_idempotency_key,v_user);
 update procurement.quality_dispositions set disposition_status='APPLIED' where quality_disposition_id=p_quality_disposition_id;
 return jsonb_build_object('status','APPLIED','inventory_lot_id',v_lot.inventory_lot_id,'receipt_movement_id',v_receipt_movement,'release_movement_id',v_release_movement,'applied_quantity',v_d.disposition_quantity);
end;$function$

