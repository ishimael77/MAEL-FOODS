-- MAEL FOODS migration 0010: warehouse and inventory foundation.
-- Establishes master data and ledgers only. No receipt is posted to saleable stock here.
BEGIN;
CREATE SCHEMA IF NOT EXISTS inventory;
CREATE SCHEMA IF NOT EXISTS logistics;
REVOKE ALL ON SCHEMA inventory,logistics FROM PUBLIC,anon,authenticated;
CREATE TABLE logistics.warehouses (
 warehouse_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), warehouse_code varchar(40) UNIQUE NOT NULL,
 warehouse_name varchar(160) NOT NULL, warehouse_type varchar(24) NOT NULL, warehouse_status varchar(20) NOT NULL DEFAULT 'ACTIVE',
 organisation_id uuid REFERENCES org.organisations(organisation_id) ON DELETE RESTRICT,
 address_snapshot jsonb NOT NULL, timezone_name varchar(80) NOT NULL DEFAULT 'Africa/Dar_es_Salaam',
 is_third_party boolean NOT NULL DEFAULT false, created_at timestamptz NOT NULL DEFAULT now(),
 created_by uuid REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 CHECK(warehouse_type IN('OWNED','LEASED','THIRD_PARTY','CROSS_DOCK','VIRTUAL')),
 CHECK(warehouse_status IN('ACTIVE','INACTIVE','UNDER_MAINTENANCE','CLOSED')),
 CHECK((warehouse_type='THIRD_PARTY' AND organisation_id IS NOT NULL AND is_third_party) OR warehouse_type<>'THIRD_PARTY')
);
CREATE TABLE logistics.warehouse_zones (
 warehouse_zone_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), warehouse_id uuid NOT NULL REFERENCES logistics.warehouses(warehouse_id) ON DELETE RESTRICT,
 zone_code varchar(40) NOT NULL, zone_name varchar(120) NOT NULL, zone_type varchar(24) NOT NULL, zone_status varchar(20) NOT NULL DEFAULT 'ACTIVE',
 UNIQUE(warehouse_id,zone_code), CHECK(zone_type IN('RECEIVING','INSPECTION','QUARANTINE','STORAGE','PICKING','DISPATCH','RETURNS','COLD_STORAGE','OTHER')),
 CHECK(zone_status IN('ACTIVE','INACTIVE','BLOCKED'))
);
CREATE TABLE logistics.storage_locations (
 storage_location_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), warehouse_zone_id uuid NOT NULL REFERENCES logistics.warehouse_zones(warehouse_zone_id) ON DELETE RESTRICT,
 location_code varchar(60) NOT NULL, location_name varchar(120), location_type varchar(24) NOT NULL DEFAULT 'BIN',
 location_status varchar(20) NOT NULL DEFAULT 'ACTIVE', temperature_min_c numeric(6,2), temperature_max_c numeric(6,2),
 UNIQUE(warehouse_zone_id,location_code), CHECK(location_type IN('BIN','RACK','FLOOR','BULK','COLD_ROOM','DOCK','STAGING','OTHER')),
 CHECK(location_status IN('ACTIVE','INACTIVE','BLOCKED')),
 CHECK(temperature_min_c IS NULL OR temperature_max_c IS NULL OR temperature_min_c<=temperature_max_c)
);
CREATE TABLE inventory.stock_scopes (
 stock_scope_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), product_id uuid NOT NULL REFERENCES catalog.products(product_id) ON DELETE RESTRICT,
 warehouse_id uuid NOT NULL REFERENCES logistics.warehouses(warehouse_id) ON DELETE RESTRICT,
 product_variant_id uuid REFERENCES catalog.product_variants(product_variant_id) ON DELETE RESTRICT,
 base_unit_id uuid NOT NULL REFERENCES core.measurement_units(unit_id) ON DELETE RESTRICT,
 on_hand_quantity numeric(20,6) NOT NULL DEFAULT 0, reserved_quantity numeric(20,6) NOT NULL DEFAULT 0,
 quarantined_quantity numeric(20,6) NOT NULL DEFAULT 0,
 available_quantity numeric(20,6) GENERATED ALWAYS AS(on_hand_quantity-reserved_quantity-quarantined_quantity) STORED,
 moving_average_unit_cost numeric(20,4) NOT NULL DEFAULT 0, inventory_value numeric(20,4) NOT NULL DEFAULT 0,
 last_movement_at timestamptz, updated_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(product_id,warehouse_id,product_variant_id),
 CHECK(on_hand_quantity>=0 AND reserved_quantity>=0 AND quarantined_quantity>=0),
 CHECK(reserved_quantity+quarantined_quantity<=on_hand_quantity), CHECK(moving_average_unit_cost>=0 AND inventory_value>=0)
);
CREATE UNIQUE INDEX stock_scopes_no_variant_uq ON inventory.stock_scopes(product_id,warehouse_id) WHERE product_variant_id IS NULL;
CREATE INDEX stock_scopes_warehouse_product_idx ON inventory.stock_scopes(warehouse_id,product_id);
CREATE TABLE inventory.inventory_lots (
 inventory_lot_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), lot_code varchar(100) UNIQUE NOT NULL,
 product_id uuid NOT NULL REFERENCES catalog.products(product_id) ON DELETE RESTRICT,
 product_variant_id uuid REFERENCES catalog.product_variants(product_variant_id) ON DELETE RESTRICT,
 warehouse_id uuid NOT NULL REFERENCES logistics.warehouses(warehouse_id) ON DELETE RESTRICT,
 supplier_organisation_id uuid REFERENCES org.organisations(organisation_id) ON DELETE RESTRICT,
 supplier_batch_reference varchar(120), manufacture_date date, received_date date NOT NULL DEFAULT CURRENT_DATE, expiry_date date,
 lot_status varchar(24) NOT NULL DEFAULT 'QUARANTINED', quality_status varchar(24) NOT NULL DEFAULT 'PENDING',
 source_goods_receipt_line_id uuid REFERENCES procurement.goods_receipt_lines(goods_receipt_line_id) ON DELETE RESTRICT,
 created_at timestamptz NOT NULL DEFAULT now(),
 CHECK(expiry_date IS NULL OR manufacture_date IS NULL OR expiry_date>=manufacture_date),
 CHECK(lot_status IN('QUARANTINED','AVAILABLE','BLOCKED','EXPIRED','RECALLED','DEPLETED','CLOSED')),
 CHECK(quality_status IN('PENDING','APPROVED','CONDITIONAL','REJECTED','QUARANTINED'))
);
CREATE INDEX inventory_lots_fefo_idx ON inventory.inventory_lots(product_id,warehouse_id,expiry_date,received_date) WHERE lot_status='AVAILABLE';
CREATE TABLE inventory.lot_balances (
 lot_balance_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), inventory_lot_id uuid NOT NULL REFERENCES inventory.inventory_lots(inventory_lot_id) ON DELETE RESTRICT,
 storage_location_id uuid NOT NULL REFERENCES logistics.storage_locations(storage_location_id) ON DELETE RESTRICT,
 on_hand_quantity numeric(20,6) NOT NULL DEFAULT 0, reserved_quantity numeric(20,6) NOT NULL DEFAULT 0,
 quarantined_quantity numeric(20,6) NOT NULL DEFAULT 0, updated_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(inventory_lot_id,storage_location_id), CHECK(on_hand_quantity>=0 AND reserved_quantity>=0 AND quarantined_quantity>=0),
 CHECK(reserved_quantity+quarantined_quantity<=on_hand_quantity)
);
CREATE INDEX lot_balances_location_idx ON inventory.lot_balances(storage_location_id);
CREATE TABLE inventory.inventory_movements (
 inventory_movement_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), movement_number varchar(60) UNIQUE NOT NULL,
 movement_type varchar(30) NOT NULL, movement_status varchar(20) NOT NULL DEFAULT 'DRAFT',
 movement_at timestamptz NOT NULL DEFAULT now(), warehouse_id uuid NOT NULL REFERENCES logistics.warehouses(warehouse_id) ON DELETE RESTRICT,
 source_warehouse_id uuid REFERENCES logistics.warehouses(warehouse_id) ON DELETE RESTRICT,
 destination_warehouse_id uuid REFERENCES logistics.warehouses(warehouse_id) ON DELETE RESTRICT,
 goods_receipt_id uuid REFERENCES procurement.goods_receipts(goods_receipt_id) ON DELETE RESTRICT,
 reference_note varchar(200), reason text, created_by uuid NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 posted_by uuid REFERENCES identity.profiles(user_id) ON DELETE RESTRICT, posted_at timestamptz,
 reversed_movement_id uuid REFERENCES inventory.inventory_movements(inventory_movement_id) ON DELETE RESTRICT,
 created_at timestamptz NOT NULL DEFAULT now(),
 CHECK(movement_type IN('RECEIPT','ISSUE','TRANSFER','ADJUSTMENT_IN','ADJUSTMENT_OUT','QUARANTINE','RELEASE_QUARANTINE','RETURN','WRITE_OFF','REVERSAL')),
 CHECK(movement_status IN('DRAFT','PENDING_APPROVAL','APPROVED','POSTED','REJECTED','CANCELLED','REVERSED')),
 CHECK((movement_status='POSTED' AND posted_by IS NOT NULL AND posted_at IS NOT NULL) OR movement_status<>'POSTED'),
 CHECK(reversed_movement_id IS NULL OR reversed_movement_id<>inventory_movement_id)
);
CREATE TABLE inventory.inventory_movement_lines (
 inventory_movement_line_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 inventory_movement_id uuid NOT NULL REFERENCES inventory.inventory_movements(inventory_movement_id) ON DELETE RESTRICT,
 line_number integer NOT NULL, stock_scope_id uuid NOT NULL REFERENCES inventory.stock_scopes(stock_scope_id) ON DELETE RESTRICT,
 inventory_lot_id uuid REFERENCES inventory.inventory_lots(inventory_lot_id) ON DELETE RESTRICT,
 from_storage_location_id uuid REFERENCES logistics.storage_locations(storage_location_id) ON DELETE RESTRICT,
 to_storage_location_id uuid REFERENCES logistics.storage_locations(storage_location_id) ON DELETE RESTRICT,
 quantity numeric(20,6) NOT NULL, unit_cost numeric(20,4), extended_value numeric(20,4),
 goods_receipt_line_id uuid REFERENCES procurement.goods_receipt_lines(goods_receipt_line_id) ON DELETE RESTRICT, reason text,
 UNIQUE(inventory_movement_id,line_number), CHECK(line_number>0 AND quantity>0),
 CHECK(unit_cost IS NULL OR unit_cost>=0), CHECK(extended_value IS NULL OR extended_value>=0),
 CHECK(from_storage_location_id IS NULL OR to_storage_location_id IS NULL OR from_storage_location_id<>to_storage_location_id)
);
CREATE INDEX inventory_movements_warehouse_date_idx ON inventory.inventory_movements(warehouse_id,movement_at DESC);
CREATE INDEX inventory_movement_lines_scope_idx ON inventory.inventory_movement_lines(stock_scope_id);
CREATE INDEX inventory_movement_lines_lot_idx ON inventory.inventory_movement_lines(inventory_lot_id);
CREATE TABLE inventory.inventory_cost_layers (
 inventory_cost_layer_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), stock_scope_id uuid NOT NULL REFERENCES inventory.stock_scopes(stock_scope_id) ON DELETE RESTRICT,
 inventory_lot_id uuid REFERENCES inventory.inventory_lots(inventory_lot_id) ON DELETE RESTRICT,
 source_movement_line_id uuid NOT NULL REFERENCES inventory.inventory_movement_lines(inventory_movement_line_id) ON DELETE RESTRICT,
 original_quantity numeric(20,6) NOT NULL, remaining_quantity numeric(20,6) NOT NULL, unit_cost numeric(20,4) NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(),
 CHECK(original_quantity>0 AND remaining_quantity>=0 AND remaining_quantity<=original_quantity AND unit_cost>=0)
);
CREATE INDEX inventory_cost_layers_scope_idx ON inventory.inventory_cost_layers(stock_scope_id,created_at);
CREATE TABLE inventory.stock_adjustment_requests (
 stock_adjustment_request_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), request_number varchar(60) UNIQUE NOT NULL,
 stock_scope_id uuid NOT NULL REFERENCES inventory.stock_scopes(stock_scope_id) ON DELETE RESTRICT,
 inventory_lot_id uuid REFERENCES inventory.inventory_lots(inventory_lot_id) ON DELETE RESTRICT,
 adjustment_direction varchar(12) NOT NULL, adjustment_quantity numeric(20,6) NOT NULL,
 reason_code varchar(40) NOT NULL, justification text NOT NULL, request_status varchar(20) NOT NULL DEFAULT 'PENDING',
 requested_by uuid NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT, requested_at timestamptz NOT NULL DEFAULT now(),
 approved_by uuid REFERENCES identity.profiles(user_id) ON DELETE RESTRICT, approved_at timestamptz,
 CHECK(adjustment_direction IN('INCREASE','DECREASE')), CHECK(adjustment_quantity>0 AND btrim(justification)<>''),
 CHECK(request_status IN('PENDING','APPROVED','REJECTED','POSTED','CANCELLED')),
 CHECK(approved_by IS NULL OR approved_by<>requested_by)
);
CREATE OR REPLACE FUNCTION inventory.validate_stock_scope_variant() RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
 IF NEW.product_variant_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM catalog.product_variants v WHERE v.product_variant_id=NEW.product_variant_id AND v.product_id=NEW.product_id)
 THEN RAISE EXCEPTION 'Stock scope variant must belong to its product'; END IF; RETURN NEW;
END; $$;
CREATE TRIGGER stock_scope_variant_match_trg BEFORE INSERT OR UPDATE OF product_id,product_variant_id ON inventory.stock_scopes FOR EACH ROW EXECUTE FUNCTION inventory.validate_stock_scope_variant();
CREATE OR REPLACE FUNCTION inventory.validate_lot_location_scope() RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
DECLARE v_product uuid; v_warehouse uuid; v_location_warehouse uuid;
BEGIN
 SELECT product_id,warehouse_id INTO v_product,v_warehouse FROM inventory.inventory_lots WHERE inventory_lot_id=NEW.inventory_lot_id;
 SELECT z.warehouse_id INTO v_location_warehouse FROM logistics.storage_locations l JOIN logistics.warehouse_zones z ON z.warehouse_zone_id=l.warehouse_zone_id WHERE l.storage_location_id=NEW.storage_location_id;
 IF v_product IS NULL OR v_location_warehouse IS NULL OR v_warehouse<>v_location_warehouse THEN RAISE EXCEPTION 'Lot and storage location must belong to same warehouse'; END IF;
 RETURN NEW;
END; $$;
CREATE TRIGGER lot_balance_location_match_trg BEFORE INSERT OR UPDATE OF inventory_lot_id,storage_location_id ON inventory.lot_balances FOR EACH ROW EXECUTE FUNCTION inventory.validate_lot_location_scope();
CREATE OR REPLACE FUNCTION inventory.validate_movement_line_scope() RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
DECLARE v_scope_product uuid; v_scope_wh uuid; v_scope_variant uuid; v_lot_product uuid; v_lot_wh uuid; v_lot_variant uuid; v_from_wh uuid; v_to_wh uuid;
BEGIN
 SELECT product_id,warehouse_id,product_variant_id INTO v_scope_product,v_scope_wh,v_scope_variant FROM inventory.stock_scopes WHERE stock_scope_id=NEW.stock_scope_id;
 IF NEW.inventory_lot_id IS NOT NULL THEN
  SELECT product_id,warehouse_id,product_variant_id INTO v_lot_product,v_lot_wh,v_lot_variant FROM inventory.inventory_lots WHERE inventory_lot_id=NEW.inventory_lot_id;
  IF v_lot_product IS DISTINCT FROM v_scope_product OR v_lot_wh IS DISTINCT FROM v_scope_wh OR v_lot_variant IS DISTINCT FROM v_scope_variant THEN RAISE EXCEPTION 'Movement lot must match product, variant and warehouse stock scope'; END IF;
 END IF;
 IF NEW.from_storage_location_id IS NOT NULL THEN SELECT z.warehouse_id INTO v_from_wh FROM logistics.storage_locations l JOIN logistics.warehouse_zones z ON z.warehouse_zone_id=l.warehouse_zone_id WHERE l.storage_location_id=NEW.from_storage_location_id; END IF;
 IF NEW.to_storage_location_id IS NOT NULL THEN SELECT z.warehouse_id INTO v_to_wh FROM logistics.storage_locations l JOIN logistics.warehouse_zones z ON z.warehouse_zone_id=l.warehouse_zone_id WHERE l.storage_location_id=NEW.to_storage_location_id; END IF;
 IF (v_from_wh IS NOT NULL AND v_from_wh<>v_scope_wh) OR (v_to_wh IS NOT NULL AND v_to_wh<>v_scope_wh) THEN RAISE EXCEPTION 'Movement locations must belong to stock scope warehouse'; END IF;
 RETURN NEW;
END; $$;
CREATE TRIGGER movement_line_scope_match_trg BEFORE INSERT OR UPDATE OF stock_scope_id,inventory_lot_id,from_storage_location_id,to_storage_location_id ON inventory.inventory_movement_lines FOR EACH ROW EXECUTE FUNCTION inventory.validate_movement_line_scope();
ALTER TABLE logistics.warehouses ENABLE ROW LEVEL SECURITY;
ALTER TABLE logistics.warehouse_zones ENABLE ROW LEVEL SECURITY;
ALTER TABLE logistics.storage_locations ENABLE ROW LEVEL SECURITY;
DO $$ DECLARE r record; BEGIN FOR r IN SELECT tablename FROM pg_tables WHERE schemaname='inventory' LOOP EXECUTE format('ALTER TABLE inventory.%I ENABLE ROW LEVEL SECURITY',r.tablename); END LOOP; END $$;
REVOKE ALL ON ALL TABLES IN SCHEMA inventory,logistics FROM PUBLIC,anon,authenticated;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA inventory,logistics FROM PUBLIC,anon,authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA inventory REVOKE ALL ON TABLES FROM PUBLIC,anon,authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA logistics REVOKE ALL ON TABLES FROM PUBLIC,anon,authenticated;
COMMIT;