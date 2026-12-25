-- MAEL FOODS migration 0011: atomic inventory posting engine.
-- Requires approved movement header and lot-tracked lines.
BEGIN;
CREATE TABLE inventory.inventory_posting_requests (
 posting_request_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 idempotency_key uuid NOT NULL UNIQUE,
 inventory_movement_id uuid NOT NULL REFERENCES inventory.inventory_movements(inventory_movement_id) ON DELETE RESTRICT,
 requested_by uuid NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 requested_at timestamptz NOT NULL DEFAULT now(),
 result_status varchar(16) NOT NULL DEFAULT 'PROCESSING',
 completed_at timestamptz,
 CHECK(result_status IN('PROCESSING','SUCCEEDED','FAILED'))
);
CREATE INDEX inventory_posting_requests_movement_idx ON inventory.inventory_posting_requests(inventory_movement_id);
CREATE OR REPLACE FUNCTION inventory.post_inventory_movement(p_movement_id uuid,p_idempotency_key uuid,p_posted_by uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE v_request uuid; v_existing uuid; v_movement inventory.inventory_movements%ROWTYPE;
 v_line record; v_scope inventory.stock_scopes%ROWTYPE; v_lot inventory.inventory_lots%ROWTYPE;
 v_new_qty numeric(20,6); v_new_value numeric(20,4); v_unit_cost numeric(20,4);
BEGIN
 IF p_idempotency_key IS NULL OR p_movement_id IS NULL OR p_posted_by IS NULL THEN RAISE EXCEPTION 'Movement, idempotency key and posting actor are required'; END IF;
 SELECT inventory_movement_id INTO v_existing FROM inventory.inventory_posting_requests WHERE idempotency_key=p_idempotency_key;
 IF v_existing IS NOT NULL THEN IF v_existing<>p_movement_id THEN RAISE EXCEPTION 'Idempotency key already used for another movement'; END IF; RETURN p_movement_id; END IF;
 SELECT * INTO v_movement FROM inventory.inventory_movements WHERE inventory_movement_id=p_movement_id FOR UPDATE;
 IF NOT FOUND OR v_movement.movement_status<>'APPROVED' THEN RAISE EXCEPTION 'Movement must exist and be approved'; END IF;
 IF NOT EXISTS(SELECT 1 FROM inventory.inventory_movement_lines WHERE inventory_movement_id=p_movement_id) THEN RAISE EXCEPTION 'Movement has no lines'; END IF;
 INSERT INTO inventory.inventory_posting_requests(idempotency_key,inventory_movement_id,requested_by) VALUES(p_idempotency_key,p_movement_id,p_posted_by) RETURNING posting_request_id INTO v_request;
 FOR v_line IN SELECT * FROM inventory.inventory_movement_lines WHERE inventory_movement_id=p_movement_id ORDER BY stock_scope_id,inventory_movement_line_id LOOP
  SELECT * INTO v_scope FROM inventory.stock_scopes WHERE stock_scope_id=v_line.stock_scope_id FOR UPDATE;
  SELECT * INTO v_lot FROM inventory.inventory_lots WHERE inventory_lot_id=v_line.inventory_lot_id FOR UPDATE;
  IF NOT FOUND OR v_lot.product_id<>v_scope.product_id OR v_lot.product_variant_id IS DISTINCT FROM v_scope.product_variant_id OR v_lot.warehouse_id<>v_scope.warehouse_id THEN RAISE EXCEPTION 'Movement lot does not match stock scope'; END IF;
  IF v_scope.warehouse_id<>v_movement.warehouse_id THEN RAISE EXCEPTION 'Movement warehouse mismatch'; END IF;
  IF v_movement.movement_type IN('RECEIPT','ADJUSTMENT_IN','RETURN','RELEASE_QUARANTINE') AND v_line.to_storage_location_id IS NULL THEN RAISE EXCEPTION 'Inbound movement requires destination location'; END IF;
  IF v_movement.movement_type IN('ISSUE','ADJUSTMENT_OUT','WRITE_OFF','QUARANTINE') AND v_line.from_storage_location_id IS NULL THEN RAISE EXCEPTION 'Outbound movement requires source location'; END IF;
  IF v_movement.movement_type IN('RECEIPT','ADJUSTMENT_IN','RETURN') THEN
   v_unit_cost:=coalesce(v_line.unit_cost,0); v_new_qty:=v_scope.on_hand_quantity+v_line.quantity; v_new_value:=v_scope.inventory_value+v_line.quantity*v_unit_cost;
   UPDATE inventory.stock_scopes SET on_hand_quantity=v_new_qty,quarantined_quantity=quarantined_quantity+v_line.quantity,inventory_value=v_new_value,moving_average_unit_cost=round(v_new_value/v_new_qty,4),last_movement_at=now(),updated_at=now() WHERE stock_scope_id=v_scope.stock_scope_id;
   UPDATE inventory.inventory_movement_lines SET unit_cost=v_unit_cost,extended_value=round(v_line.quantity*v_unit_cost,4) WHERE inventory_movement_line_id=v_line.inventory_movement_line_id;
   UPDATE inventory.inventory_lots SET lot_status='QUARANTINED',quality_status='PENDING' WHERE inventory_lot_id=v_lot.inventory_lot_id;
   INSERT INTO inventory.lot_balances(inventory_lot_id,storage_location_id,on_hand_quantity,quarantined_quantity) VALUES(v_line.inventory_lot_id,v_line.to_storage_location_id,v_line.quantity,v_line.quantity)
   ON CONFLICT(inventory_lot_id,storage_location_id) DO UPDATE SET on_hand_quantity=inventory.lot_balances.on_hand_quantity+EXCLUDED.on_hand_quantity,quarantined_quantity=inventory.lot_balances.quarantined_quantity+EXCLUDED.quarantined_quantity,updated_at=now();
  ELSIF v_movement.movement_type IN('ISSUE','ADJUSTMENT_OUT','WRITE_OFF') THEN
   IF v_scope.available_quantity<v_line.quantity THEN RAISE EXCEPTION 'Insufficient available stock'; END IF;
   v_unit_cost:=v_scope.moving_average_unit_cost; v_new_qty:=v_scope.on_hand_quantity-v_line.quantity; v_new_value:=greatest(0,v_scope.inventory_value-round(v_line.quantity*v_unit_cost,4));
   UPDATE inventory.stock_scopes SET on_hand_quantity=v_new_qty,inventory_value=v_new_value,moving_average_unit_cost=CASE WHEN v_new_qty=0 THEN 0 ELSE round(v_new_value/v_new_qty,4) END,last_movement_at=now(),updated_at=now() WHERE stock_scope_id=v_scope.stock_scope_id;
   UPDATE inventory.inventory_movement_lines SET unit_cost=v_unit_cost,extended_value=round(v_line.quantity*v_unit_cost,4) WHERE inventory_movement_line_id=v_line.inventory_movement_line_id;
   UPDATE inventory.lot_balances SET on_hand_quantity=on_hand_quantity-v_line.quantity,updated_at=now() WHERE inventory_lot_id=v_line.inventory_lot_id AND storage_location_id=v_line.from_storage_location_id AND on_hand_quantity-reserved_quantity-quarantined_quantity>=v_line.quantity;
   IF NOT FOUND THEN RAISE EXCEPTION 'Insufficient available lot balance'; END IF;
  ELSIF v_movement.movement_type='QUARANTINE' THEN
   IF v_scope.available_quantity<v_line.quantity THEN RAISE EXCEPTION 'Insufficient available stock to quarantine'; END IF;
   UPDATE inventory.stock_scopes SET quarantined_quantity=quarantined_quantity+v_line.quantity,updated_at=now() WHERE stock_scope_id=v_scope.stock_scope_id;
   UPDATE inventory.lot_balances SET quarantined_quantity=quarantined_quantity+v_line.quantity,updated_at=now() WHERE inventory_lot_id=v_line.inventory_lot_id AND storage_location_id=v_line.from_storage_location_id AND on_hand_quantity-reserved_quantity-quarantined_quantity>=v_line.quantity;
   IF NOT FOUND THEN RAISE EXCEPTION 'Insufficient lot quantity to quarantine'; END IF;
  ELSIF v_movement.movement_type='RELEASE_QUARANTINE' THEN
   IF v_lot.quality_status NOT IN('APPROVED','CONDITIONAL') OR v_lot.lot_status NOT IN('QUARANTINED','AVAILABLE') THEN RAISE EXCEPTION 'Lot has no approved quality disposition'; END IF;
   IF v_scope.quarantined_quantity<v_line.quantity THEN RAISE EXCEPTION 'Insufficient quarantined quantity'; END IF;
   UPDATE inventory.stock_scopes SET quarantined_quantity=quarantined_quantity-v_line.quantity,updated_at=now() WHERE stock_scope_id=v_scope.stock_scope_id;
   UPDATE inventory.lot_balances SET quarantined_quantity=quarantined_quantity-v_line.quantity,updated_at=now() WHERE inventory_lot_id=v_line.inventory_lot_id AND storage_location_id=v_line.to_storage_location_id AND quarantined_quantity>=v_line.quantity;
   IF NOT FOUND THEN RAISE EXCEPTION 'Insufficient quarantined lot balance'; END IF;
   UPDATE inventory.inventory_lots SET lot_status='AVAILABLE',quality_status='APPROVED' WHERE inventory_lot_id=v_lot.inventory_lot_id;
  ELSE RAISE EXCEPTION 'Movement type requires a dedicated workflow'; END IF;
 END LOOP;
 UPDATE inventory.inventory_movements SET movement_status='POSTED',posted_by=p_posted_by,posted_at=now() WHERE inventory_movement_id=p_movement_id;
 UPDATE inventory.inventory_posting_requests SET result_status='SUCCEEDED',completed_at=now() WHERE posting_request_id=v_request;
 RETURN p_movement_id;
END; $$;
REVOKE ALL ON FUNCTION inventory.post_inventory_movement(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated;
ALTER TABLE inventory.inventory_posting_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON inventory.inventory_posting_requests FROM PUBLIC,anon,authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA inventory REVOKE ALL ON TABLES FROM PUBLIC,anon,authenticated;
COMMIT;