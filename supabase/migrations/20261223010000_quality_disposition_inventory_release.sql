-- Controlled release of quality-approved receiving quantities into saleable inventory.
create table if not exists procurement.quality_disposition_inventory_applications (
 quality_disposition_inventory_application_id uuid primary key default gen_random_uuid(),
 quality_disposition_id uuid not null unique references procurement.quality_dispositions(quality_disposition_id) on delete restrict,
 inventory_lot_id uuid not null references inventory.inventory_lots(inventory_lot_id) on delete restrict,
 receipt_movement_id uuid not null references inventory.inventory_movements(inventory_movement_id) on delete restrict,
 release_movement_id uuid not null unique references inventory.inventory_movements(inventory_movement_id) on delete restrict,
 destination_storage_location_id uuid not null references logistics.storage_locations(storage_location_id) on delete restrict,
 applied_quantity numeric(20,6) not null check(applied_quantity>0),
 idempotency_key uuid not null unique,
 applied_by uuid not null references identity.profiles(user_id) on delete restrict,
 applied_at timestamptz not null default now()
);
alter table procurement.quality_disposition_inventory_applications enable row level security;
revoke all on procurement.quality_disposition_inventory_applications from public,anon,authenticated;
create unique index if not exists inventory_lots_source_receipt_line_uq on inventory.inventory_lots(source_goods_receipt_line_id) where source_goods_receipt_line_id is not null;

CREATE OR REPLACE FUNCTION inventory.post_inventory_movement(p_movement_id uuid, p_idempotency_key uuid, p_posted_by uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_request uuid; v_existing uuid; v_movement inventory.inventory_movements%rowtype;
 v_line record; v_scope inventory.stock_scopes%rowtype; v_lot inventory.inventory_lots%rowtype;
 v_new_qty numeric(20,6); v_new_value numeric(20,4); v_unit_cost numeric(20,4);
begin
 if p_idempotency_key is null or p_movement_id is null or p_posted_by is null then raise exception 'Movement, idempotency key and posting actor are required'; end if;
 select inventory_movement_id into v_existing from inventory.inventory_posting_requests where idempotency_key=p_idempotency_key;
 if v_existing is not null then if v_existing<>p_movement_id then raise exception 'Idempotency key already used for another movement'; end if; return p_movement_id; end if;
 select * into v_movement from inventory.inventory_movements where inventory_movement_id=p_movement_id for update;
 if not found or v_movement.movement_status<>'APPROVED' then raise exception 'Movement must exist and be approved'; end if;
 if not exists(select 1 from inventory.inventory_movement_lines where inventory_movement_id=p_movement_id) then raise exception 'Movement has no lines'; end if;
 insert into inventory.inventory_posting_requests(idempotency_key,inventory_movement_id,requested_by) values(p_idempotency_key,p_movement_id,p_posted_by) returning posting_request_id into v_request;
 for v_line in select * from inventory.inventory_movement_lines where inventory_movement_id=p_movement_id order by stock_scope_id,inventory_movement_line_id loop
  select * into v_scope from inventory.stock_scopes where stock_scope_id=v_line.stock_scope_id for update;
  select * into v_lot from inventory.inventory_lots where inventory_lot_id=v_line.inventory_lot_id for update;
  if not found or v_lot.product_id<>v_scope.product_id or v_lot.product_variant_id is distinct from v_scope.product_variant_id or v_lot.warehouse_id<>v_scope.warehouse_id then raise exception 'Movement lot does not match stock scope'; end if;
  if v_scope.warehouse_id<>v_movement.warehouse_id then raise exception 'Movement warehouse mismatch'; end if;
  if v_movement.movement_type in('RECEIPT','ADJUSTMENT_IN','RETURN','RELEASE_QUARANTINE') and v_line.to_storage_location_id is null then raise exception 'Inbound movement requires destination location'; end if;
  if v_movement.movement_type in('ISSUE','ADJUSTMENT_OUT','WRITE_OFF','QUARANTINE') and v_line.from_storage_location_id is null then raise exception 'Outbound movement requires source location'; end if;
  if v_movement.movement_type in('RECEIPT','ADJUSTMENT_IN','RETURN') then
   v_unit_cost:=coalesce(v_line.unit_cost,0); v_new_qty:=v_scope.on_hand_quantity+v_line.quantity; v_new_value:=v_scope.inventory_value+v_line.quantity*v_unit_cost;
   update inventory.stock_scopes set on_hand_quantity=v_new_qty,quarantined_quantity=quarantined_quantity+v_line.quantity,inventory_value=v_new_value,moving_average_unit_cost=round(v_new_value/v_new_qty,4),last_movement_at=now(),updated_at=now() where stock_scope_id=v_scope.stock_scope_id;
   update inventory.inventory_movement_lines set unit_cost=v_unit_cost,extended_value=round(v_line.quantity*v_unit_cost,4) where inventory_movement_line_id=v_line.inventory_movement_line_id;
   update inventory.inventory_lots set lot_status='QUARANTINED',quality_status='PENDING' where inventory_lot_id=v_lot.inventory_lot_id;
   insert into inventory.lot_balances(inventory_lot_id,storage_location_id,on_hand_quantity,quarantined_quantity) values(v_line.inventory_lot_id,v_line.to_storage_location_id,v_line.quantity,v_line.quantity)
   on conflict(inventory_lot_id,storage_location_id) do update set on_hand_quantity=inventory.lot_balances.on_hand_quantity+excluded.on_hand_quantity,quarantined_quantity=inventory.lot_balances.quarantined_quantity+excluded.quarantined_quantity,updated_at=now();
  elsif v_movement.movement_type in('ISSUE','ADJUSTMENT_OUT','WRITE_OFF') then
   if v_scope.available_quantity<v_line.quantity then raise exception 'Insufficient available stock'; end if;
   v_unit_cost:=v_scope.moving_average_unit_cost; v_new_qty:=v_scope.on_hand_quantity-v_line.quantity; v_new_value:=greatest(0,v_scope.inventory_value-round(v_line.quantity*v_unit_cost,4));
   update inventory.stock_scopes set on_hand_quantity=v_new_qty,inventory_value=v_new_value,moving_average_unit_cost=case when v_new_qty=0 then 0 else round(v_new_value/v_new_qty,4) end,last_movement_at=now(),updated_at=now() where stock_scope_id=v_scope.stock_scope_id;
   update inventory.inventory_movement_lines set unit_cost=v_unit_cost,extended_value=round(v_line.quantity*v_unit_cost,4) where inventory_movement_line_id=v_line.inventory_movement_line_id;
   update inventory.lot_balances set on_hand_quantity=on_hand_quantity-v_line.quantity,updated_at=now() where inventory_lot_id=v_line.inventory_lot_id and storage_location_id=v_line.from_storage_location_id and on_hand_quantity-reserved_quantity-quarantined_quantity>=v_line.quantity;
   if not found then raise exception 'Insufficient available lot balance'; end if;
  elsif v_movement.movement_type='QUARANTINE' then
   if v_scope.available_quantity<v_line.quantity then raise exception 'Insufficient available stock to quarantine'; end if;
   update inventory.stock_scopes set quarantined_quantity=quarantined_quantity+v_line.quantity,updated_at=now() where stock_scope_id=v_scope.stock_scope_id;
   update inventory.lot_balances set quarantined_quantity=quarantined_quantity+v_line.quantity,updated_at=now() where inventory_lot_id=v_line.inventory_lot_id and storage_location_id=v_line.from_storage_location_id and on_hand_quantity-reserved_quantity-quarantined_quantity>=v_line.quantity;
   if not found then raise exception 'Insufficient lot quantity to quarantine'; end if;
  elsif v_movement.movement_type='RELEASE_QUARANTINE' then
   if v_lot.quality_status not in('APPROVED','CONDITIONAL') or v_lot.lot_status not in('QUARANTINED','AVAILABLE') then raise exception 'Lot has not received an approved quality disposition'; end if;
   if v_line.from_storage_location_id is null or v_line.to_storage_location_id is null or v_line.from_storage_location_id=v_line.to_storage_location_id then raise exception 'Quarantine release requires distinct source and destination locations'; end if;
   if v_scope.quarantined_quantity<v_line.quantity then raise exception 'Insufficient quarantined quantity'; end if;
   update inventory.lot_balances set on_hand_quantity=on_hand_quantity-v_line.quantity,quarantined_quantity=quarantined_quantity-v_line.quantity,updated_at=now() where inventory_lot_id=v_line.inventory_lot_id and storage_location_id=v_line.from_storage_location_id and on_hand_quantity>=v_line.quantity and quarantined_quantity>=v_line.quantity;
   if not found then raise exception 'Insufficient quarantined lot balance at source'; end if;
   insert into inventory.lot_balances(inventory_lot_id,storage_location_id,on_hand_quantity,quarantined_quantity) values(v_line.inventory_lot_id,v_line.to_storage_location_id,v_line.quantity,0)
   on conflict(inventory_lot_id,storage_location_id) do update set on_hand_quantity=inventory.lot_balances.on_hand_quantity+excluded.on_hand_quantity,updated_at=now();
   update inventory.stock_scopes set quarantined_quantity=quarantined_quantity-v_line.quantity,last_movement_at=now(),updated_at=now() where stock_scope_id=v_scope.stock_scope_id;
   update inventory.inventory_lots set lot_status='AVAILABLE' where inventory_lot_id=v_lot.inventory_lot_id;
  else raise exception 'Movement type requires a dedicated workflow'; end if;
 end loop;
 update inventory.inventory_movements set movement_status='POSTED',posted_by=p_posted_by,posted_at=now() where inventory_movement_id=p_movement_id;
 update inventory.inventory_posting_requests set result_status='SUCCEEDED',completed_at=now() where posting_request_id=v_request;
 return p_movement_id;
end;$function$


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
 update inventory.inventory_lots set quality_status=case when v_d.disposition_type='CONDITIONAL_ACCEPT' then 'CONDITIONAL' else 'APPROVED' end where inventory_lot_id=v_lot.inventory_lot_id; perform inventory.post_inventory_movement(v_release_movement,p_idempotency_key,v_user);
 update inventory.inventory_lots set quality_status=case when v_d.disposition_type='CONDITIONAL_ACCEPT' then 'CONDITIONAL' else quality_status end where inventory_lot_id=v_lot.inventory_lot_id;
 insert into procurement.quality_disposition_inventory_applications(quality_disposition_id,inventory_lot_id,receipt_movement_id,release_movement_id,destination_storage_location_id,applied_quantity,idempotency_key,applied_by)
 values(p_quality_disposition_id,v_lot.inventory_lot_id,v_receipt_movement,v_release_movement,p_destination_storage_location_id,v_d.disposition_quantity,p_idempotency_key,v_user);
 update procurement.quality_dispositions set disposition_status='APPLIED' where quality_disposition_id=p_quality_disposition_id;
 return jsonb_build_object('status','APPLIED','inventory_lot_id',v_lot.inventory_lot_id,'receipt_movement_id',v_receipt_movement,'release_movement_id',v_release_movement,'applied_quantity',v_d.disposition_quantity);
end;$function$


CREATE OR REPLACE FUNCTION public.list_quality_workspace()
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select case when auth.uid() is not null and exists(select 1 from public.current_user_permissions(null::uuid)
  where permission_code in ('procurement.quality.read','procurement.quality.inspect','procurement.quality.recommend','procurement.quality.disposition'))
 then jsonb_build_object(
 'receipts',(select coalesce(jsonb_agg(jsonb_build_object('goods_receipt_id',r.goods_receipt_id,'goods_receipt_number',r.goods_receipt_number,'received_at',r.received_at,'warehouse_name',r.receiving_site_snapshot->>'warehouse_name','warehouse_id',r.receiving_site_snapshot->>'warehouse_id',
 'lines',(select coalesce(jsonb_agg(jsonb_build_object('goods_receipt_line_id',l.goods_receipt_line_id,'description',l.description_snapshot,'received_quantity',l.received_quantity,'inspected_quantity',coalesce((select sum(il.inspected_quantity) from procurement.quality_inspection_lines il join procurement.quality_inspections qi using(quality_inspection_id) where il.goods_receipt_line_id=l.goods_receipt_line_id and qi.inspection_status<>'CANCELLED'),0))),'[]'::jsonb) from procurement.goods_receipt_lines l where l.goods_receipt_id=r.goods_receipt_id))),'[]'::jsonb) from procurement.goods_receipts r where r.receipt_status='RECEIVED'),
 'locations',(select coalesce(jsonb_agg(jsonb_build_object('storage_location_id',sl.storage_location_id,'location_code',sl.location_code,'location_name',sl.location_name,'warehouse_id',z.warehouse_id)),'[]'::jsonb) from logistics.storage_locations sl join logistics.warehouse_zones z using(warehouse_zone_id) where sl.location_status='ACTIVE' and z.zone_status='ACTIVE'),'inspections',(select coalesce(jsonb_agg(jsonb_build_object('quality_inspection_id',q.quality_inspection_id,'inspection_number',q.inspection_number,'goods_receipt_id',q.goods_receipt_id,'warehouse_id',(select r.receiving_site_snapshot->>'warehouse_id' from procurement.goods_receipts r where r.goods_receipt_id=q.goods_receipt_id),'inspection_status',q.inspection_status,'review_status',q.review_status,'inspector_id',q.inspector_id,'submitted_by',q.submitted_by,'reviewed_by',q.reviewed_by,
 'lines',(select coalesce(jsonb_agg(jsonb_build_object('inspection_line_id',il.inspection_line_id,'goods_receipt_line_id',il.goods_receipt_line_id,'inspected_quantity',il.inspected_quantity,'accepted_quantity',il.accepted_quantity,'conditionally_accepted_quantity',il.conditionally_accepted_quantity,'rejected_quantity',il.rejected_quantity,'quarantined_quantity',il.quarantined_quantity,'quality_result',il.quality_result,'observations',il.observations,
 'dispositions',(select coalesce(jsonb_agg(jsonb_build_object('quality_disposition_id',d.quality_disposition_id,'disposition_type',d.disposition_type,'disposition_quantity',d.disposition_quantity,'disposition_reason',d.disposition_reason,'disposition_status',d.disposition_status,'recommended_by',d.recommended_by,'authorised_by',d.authorised_by,'authorisation_note',d.authorisation_note)),'[]'::jsonb) from procurement.quality_dispositions d where d.inspection_line_id=il.inspection_line_id)
 )),'[]'::jsonb) from procurement.quality_inspection_lines il where il.quality_inspection_id=q.quality_inspection_id)
 )),'[]'::jsonb) from procurement.quality_inspections q)
 ) else null end;
$function$


revoke all on function public.apply_authorised_quality_disposition(uuid,uuid,uuid) from public,anon;
grant execute on function public.apply_authorised_quality_disposition(uuid,uuid,uuid) to authenticated;
