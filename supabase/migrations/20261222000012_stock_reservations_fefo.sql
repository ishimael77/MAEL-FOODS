-- MAEL FOODS migration 0012: stock reservations and FEFO allocation.
-- Applied to the MAEL FOODS Supabase project.
BEGIN;
CREATE TABLE inventory.stock_reservations (
 stock_reservation_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), reservation_number varchar(60) UNIQUE NOT NULL,
 sales_order_id uuid NOT NULL REFERENCES sales.sales_orders(sales_order_id) ON DELETE RESTRICT,
 warehouse_id uuid NOT NULL REFERENCES logistics.warehouses(warehouse_id) ON DELETE RESTRICT,
 reservation_status varchar(20) NOT NULL DEFAULT 'ACTIVE', reserved_at timestamptz NOT NULL DEFAULT now(),
 expires_at timestamptz, released_at timestamptz, release_reason text,
 created_by uuid NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT, created_at timestamptz NOT NULL DEFAULT now(),
 CHECK(reservation_status IN('ACTIVE','PARTIALLY_RELEASED','RELEASED','CONSUMED','CANCELLED')),
 CHECK(expires_at IS NULL OR expires_at>reserved_at)
);
CREATE UNIQUE INDEX one_active_order_warehouse_reservation_uq ON inventory.stock_reservations(sales_order_id,warehouse_id) WHERE reservation_status IN('ACTIVE','PARTIALLY_RELEASED');
CREATE TABLE inventory.stock_reservation_allocations (
 stock_reservation_allocation_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 stock_reservation_id uuid NOT NULL REFERENCES inventory.stock_reservations(stock_reservation_id) ON DELETE RESTRICT,
 sales_order_line_id uuid NOT NULL REFERENCES sales.sales_order_lines(sales_order_line_id) ON DELETE RESTRICT,
 stock_scope_id uuid NOT NULL REFERENCES inventory.stock_scopes(stock_scope_id) ON DELETE RESTRICT,
 inventory_lot_id uuid NOT NULL REFERENCES inventory.inventory_lots(inventory_lot_id) ON DELETE RESTRICT,
 storage_location_id uuid NOT NULL REFERENCES logistics.storage_locations(storage_location_id) ON DELETE RESTRICT,
 allocated_quantity numeric(20,6) NOT NULL, consumed_quantity numeric(20,6) NOT NULL DEFAULT 0,
 released_quantity numeric(20,6) NOT NULL DEFAULT 0, allocation_status varchar(16) NOT NULL DEFAULT 'ACTIVE',
 allocated_at timestamptz NOT NULL DEFAULT now(),
 CHECK(allocated_quantity>0 AND consumed_quantity>=0 AND released_quantity>=0),
 CHECK(consumed_quantity+released_quantity<=allocated_quantity),
 CHECK(allocation_status IN('ACTIVE','PARTIALLY_CONSUMED','CONSUMED','RELEASED','PARTIALLY_RELEASED'))
);
CREATE INDEX reservation_allocations_line_idx ON inventory.stock_reservation_allocations(sales_order_line_id,allocation_status);
CREATE INDEX reservation_allocations_scope_idx ON inventory.stock_reservation_allocations(stock_scope_id,allocation_status);
CREATE TABLE inventory.reservation_idempotency (
 idempotency_key uuid PRIMARY KEY, sales_order_id uuid NOT NULL REFERENCES sales.sales_orders(sales_order_id) ON DELETE RESTRICT,
 stock_reservation_id uuid REFERENCES inventory.stock_reservations(stock_reservation_id) ON DELETE RESTRICT,
 created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE inventory.reservation_overrides (
 reservation_override_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 stock_reservation_id uuid NOT NULL REFERENCES inventory.stock_reservations(stock_reservation_id) ON DELETE RESTRICT,
 override_type varchar(24) NOT NULL, reason text NOT NULL,
 requested_by uuid NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 approved_by uuid REFERENCES identity.profiles(user_id) ON DELETE RESTRICT, approved_at timestamptz,
 created_at timestamptz NOT NULL DEFAULT now(),
 CHECK(override_type IN('REALLOCATE','PRIORITY_CHANGE','MANUAL_RELEASE')),
 CHECK(btrim(reason)<>''), CHECK(approved_by IS NULL OR approved_by<>requested_by)
);
CREATE OR REPLACE FUNCTION inventory.reserve_sales_order_stock(p_sales_order_id uuid,p_warehouse_id uuid,p_idempotency_key uuid,p_actor_id uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE v_order sales.sales_orders%ROWTYPE; v_res uuid; v_existing uuid; v_line record;
 v_scope inventory.stock_scopes%ROWTYPE; v_lot record; v_remaining numeric(20,6); v_take numeric(20,6); v_total numeric(20,6);
BEGIN
 IF p_sales_order_id IS NULL OR p_warehouse_id IS NULL OR p_idempotency_key IS NULL OR p_actor_id IS NULL THEN RAISE EXCEPTION 'Required reservation parameters missing'; END IF;
 SELECT stock_reservation_id INTO v_existing FROM inventory.reservation_idempotency WHERE idempotency_key=p_idempotency_key;
 IF v_existing IS NOT NULL THEN RETURN v_existing; END IF;
 SELECT * INTO v_order FROM sales.sales_orders WHERE sales_order_id=p_sales_order_id FOR UPDATE;
 IF NOT FOUND OR v_order.order_status<>'CONFIRMED' THEN RAISE EXCEPTION 'Only confirmed sales orders may be reserved'; END IF;
 IF v_order.credit_status_snapshot NOT IN('WITHIN_LIMIT','EXCEPTION_APPROVED') THEN RAISE EXCEPTION 'Customer credit status does not permit stock reservation'; END IF;
 IF NOT EXISTS(SELECT 1 FROM logistics.warehouses WHERE warehouse_id=p_warehouse_id AND warehouse_status='ACTIVE') THEN RAISE EXCEPTION 'Warehouse is not active'; END IF;
 IF EXISTS(SELECT 1 FROM inventory.stock_reservations WHERE sales_order_id=p_sales_order_id AND warehouse_id=p_warehouse_id AND reservation_status IN('ACTIVE','PARTIALLY_RELEASED')) THEN RAISE EXCEPTION 'Active reservation already exists'; END IF;
 INSERT INTO inventory.stock_reservations(reservation_number,sales_order_id,warehouse_id,created_by)
 VALUES('RSV-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,16)),p_sales_order_id,p_warehouse_id,p_actor_id) RETURNING stock_reservation_id INTO v_res;
 INSERT INTO inventory.reservation_idempotency(idempotency_key,sales_order_id,stock_reservation_id) VALUES(p_idempotency_key,p_sales_order_id,v_res);
 FOR v_line IN SELECT * FROM sales.sales_order_lines WHERE sales_order_id=p_sales_order_id ORDER BY line_no LOOP
  SELECT * INTO v_scope FROM inventory.stock_scopes WHERE product_id=v_line.product_id AND warehouse_id=p_warehouse_id AND product_variant_id IS NOT DISTINCT FROM v_line.product_variant_id FOR UPDATE;
  IF NOT FOUND THEN CONTINUE; END IF;
  v_remaining:=v_line.ordered_quantity;
  FOR v_lot IN
   SELECT b.inventory_lot_id,b.storage_location_id,b.on_hand_quantity,b.reserved_quantity,b.quarantined_quantity,l.expiry_date,l.received_date
   FROM inventory.lot_balances b JOIN inventory.inventory_lots l ON l.inventory_lot_id=b.inventory_lot_id
   JOIN logistics.storage_locations sl ON sl.storage_location_id=b.storage_location_id
   JOIN logistics.warehouse_zones z ON z.warehouse_zone_id=sl.warehouse_zone_id
   WHERE l.product_id=v_line.product_id AND l.product_variant_id IS NOT DISTINCT FROM v_line.product_variant_id
    AND l.warehouse_id=p_warehouse_id AND l.lot_status='AVAILABLE' AND l.quality_status IN('APPROVED','CONDITIONAL')
    AND (l.expiry_date IS NULL OR l.expiry_date>=CURRENT_DATE) AND sl.location_status='ACTIVE' AND z.zone_status='ACTIVE'
    AND b.on_hand_quantity-b.reserved_quantity-b.quarantined_quantity>0
   ORDER BY l.expiry_date NULLS LAST,l.received_date,b.inventory_lot_id FOR UPDATE OF b
  LOOP
   EXIT WHEN v_remaining<=0;
   v_take:=least(v_remaining,v_lot.on_hand_quantity-v_lot.reserved_quantity-v_lot.quarantined_quantity);
   IF v_take<=0 THEN CONTINUE; END IF;
   INSERT INTO inventory.stock_reservation_allocations(stock_reservation_id,sales_order_line_id,stock_scope_id,inventory_lot_id,storage_location_id,allocated_quantity)
   VALUES(v_res,v_line.sales_order_line_id,v_scope.stock_scope_id,v_lot.inventory_lot_id,v_lot.storage_location_id,v_take);
   UPDATE inventory.lot_balances SET reserved_quantity=reserved_quantity+v_take,updated_at=now() WHERE inventory_lot_id=v_lot.inventory_lot_id AND storage_location_id=v_lot.storage_location_id;
   UPDATE inventory.stock_scopes SET reserved_quantity=reserved_quantity+v_take,updated_at=now() WHERE stock_scope_id=v_scope.stock_scope_id;
   v_remaining:=v_remaining-v_take;
  END LOOP;
 END LOOP;
 SELECT coalesce(sum(allocated_quantity),0) INTO v_total FROM inventory.stock_reservation_allocations WHERE stock_reservation_id=v_res;
 IF v_total=0 THEN UPDATE inventory.stock_reservations SET reservation_status='RELEASED',released_at=now(),release_reason='No eligible saleable stock available' WHERE stock_reservation_id=v_res; END IF;
 RETURN v_res;
END; $$;
REVOKE ALL ON FUNCTION inventory.reserve_sales_order_stock(uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated;
ALTER TABLE inventory.stock_reservations ENABLE ROW LEVEL SECURITY;
ALTER TABLE inventory.stock_reservation_allocations ENABLE ROW LEVEL SECURITY;
ALTER TABLE inventory.reservation_idempotency ENABLE ROW LEVEL SECURITY;
ALTER TABLE inventory.reservation_overrides ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA inventory FROM PUBLIC,anon,authenticated;
COMMIT;