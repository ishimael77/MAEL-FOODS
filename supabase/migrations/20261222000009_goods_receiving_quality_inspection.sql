-- MAEL FOODS migration 0009: goods receiving and quality inspection.
-- Adds receiving and quality-control records. This migration does NOT post inventory.
BEGIN;
CREATE TABLE procurement.goods_receipts (
 goods_receipt_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 goods_receipt_number varchar(60) UNIQUE NOT NULL,
 purchase_order_id uuid NOT NULL REFERENCES procurement.purchase_orders(purchase_order_id) ON DELETE RESTRICT,
 supplier_organisation_id uuid NOT NULL REFERENCES org.organisations(organisation_id) ON DELETE RESTRICT,
 supplier_delivery_reference varchar(120), delivery_note_reference varchar(120),
 received_at timestamptz NOT NULL DEFAULT now(), receiving_site_snapshot jsonb NOT NULL,
 receipt_status varchar(24) NOT NULL DEFAULT 'DRAFT',
 received_by uuid NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 submitted_at timestamptz, submitted_by uuid REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 notes text, created_at timestamptz NOT NULL DEFAULT now(),
 CHECK(receipt_status IN('DRAFT','RECEIVED','UNDER_INSPECTION','PARTIALLY_ACCEPTED','ACCEPTED','PARTIALLY_REJECTED','REJECTED','CANCELLED')),
 CHECK(submitted_by IS NULL OR submitted_by<>received_by)
);
CREATE TABLE procurement.goods_receipt_lines (
 goods_receipt_line_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 goods_receipt_id uuid NOT NULL REFERENCES procurement.goods_receipts(goods_receipt_id) ON DELETE RESTRICT,
 purchase_order_line_id uuid NOT NULL REFERENCES procurement.purchase_order_lines(purchase_order_line_id) ON DELETE RESTRICT,
 line_number integer NOT NULL, product_id uuid NOT NULL REFERENCES catalog.products(product_id) ON DELETE RESTRICT,
 product_variant_id uuid REFERENCES catalog.product_variants(product_variant_id) ON DELETE RESTRICT,
 received_quantity numeric(20,6) NOT NULL, unit_id uuid NOT NULL REFERENCES core.measurement_units(unit_id) ON DELETE RESTRICT,
 supplier_batch_reference varchar(120), internal_lot_reference varchar(120), manufacture_date date, expiry_date date,
 packaging_condition varchar(24) NOT NULL DEFAULT 'NOT_ASSESSED',
 line_status varchar(24) NOT NULL DEFAULT 'PENDING_INSPECTION', description_snapshot text NOT NULL,
 UNIQUE(goods_receipt_id,line_number), CHECK(line_number>0 AND received_quantity>0),
 CHECK(expiry_date IS NULL OR manufacture_date IS NULL OR expiry_date>=manufacture_date),
 CHECK(packaging_condition IN('NOT_ASSESSED','ACCEPTABLE','DAMAGED','COMPROMISED','NOT_APPLICABLE')),
 CHECK(line_status IN('PENDING_INSPECTION','UNDER_INSPECTION','PARTIALLY_ACCEPTED','ACCEPTED','PARTIALLY_REJECTED','REJECTED','QUARANTINED'))
);
CREATE TABLE procurement.quality_inspections (
 quality_inspection_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), inspection_number varchar(60) UNIQUE NOT NULL,
 goods_receipt_id uuid NOT NULL REFERENCES procurement.goods_receipts(goods_receipt_id) ON DELETE RESTRICT,
 inspection_status varchar(24) NOT NULL DEFAULT 'DRAFT', inspection_type varchar(24) NOT NULL DEFAULT 'RECEIVING',
 inspected_at timestamptz, inspector_id uuid REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 submitted_at timestamptz, submitted_by uuid REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 review_status varchar(24) NOT NULL DEFAULT 'PENDING_REVIEW', reviewed_at timestamptz,
 reviewed_by uuid REFERENCES identity.profiles(user_id) ON DELETE RESTRICT, review_notes text,
 created_at timestamptz NOT NULL DEFAULT now(),
 CHECK(inspection_status IN('DRAFT','IN_PROGRESS','SUBMITTED','REVIEWED','CANCELLED')),
 CHECK(inspection_type IN('RECEIVING','RE_INSPECTION','SUPPLIER_CLAIM')),
 CHECK(review_status IN('PENDING_REVIEW','APPROVED','RETURNED_FOR_REWORK')),
 CHECK(inspector_id IS NULL OR reviewed_by IS NULL OR inspector_id<>reviewed_by),
 CHECK(submitted_by IS NULL OR submitted_by<>inspector_id)
);
CREATE TABLE procurement.quality_inspection_lines (
 inspection_line_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 quality_inspection_id uuid NOT NULL REFERENCES procurement.quality_inspections(quality_inspection_id) ON DELETE RESTRICT,
 goods_receipt_line_id uuid NOT NULL REFERENCES procurement.goods_receipt_lines(goods_receipt_line_id) ON DELETE RESTRICT,
 inspected_quantity numeric(20,6) NOT NULL, accepted_quantity numeric(20,6) NOT NULL DEFAULT 0,
 conditionally_accepted_quantity numeric(20,6) NOT NULL DEFAULT 0, rejected_quantity numeric(20,6) NOT NULL DEFAULT 0,
 quarantined_quantity numeric(20,6) NOT NULL DEFAULT 0, quality_result varchar(24) NOT NULL DEFAULT 'PENDING',
 inspection_criteria_snapshot jsonb NOT NULL DEFAULT '{}'::jsonb, observations text,
 evidence_document_ids uuid[] NOT NULL DEFAULT '{}', UNIQUE(quality_inspection_id,goods_receipt_line_id),
 CHECK(inspected_quantity>0),
 CHECK(accepted_quantity>=0 AND conditionally_accepted_quantity>=0 AND rejected_quantity>=0 AND quarantined_quantity>=0),
 CHECK(accepted_quantity+conditionally_accepted_quantity+rejected_quantity+quarantined_quantity=inspected_quantity),
 CHECK(quality_result IN('PENDING','PASS','CONDITIONAL_PASS','FAIL','QUARANTINE','PARTIAL'))
);
CREATE TABLE procurement.quality_dispositions (
 quality_disposition_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 inspection_line_id uuid NOT NULL REFERENCES procurement.quality_inspection_lines(inspection_line_id) ON DELETE RESTRICT,
 disposition_type varchar(24) NOT NULL, disposition_quantity numeric(20,6) NOT NULL, disposition_reason text NOT NULL,
 recommended_by uuid NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 recommended_at timestamptz NOT NULL DEFAULT now(), authorised_by uuid REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 authorised_at timestamptz, disposition_status varchar(20) NOT NULL DEFAULT 'PENDING', authorisation_note text,
 CHECK(disposition_type IN('ACCEPT','CONDITIONAL_ACCEPT','REJECT','QUARANTINE','RETURN_TO_SUPPLIER','REWORK')),
 CHECK(disposition_quantity>0 AND btrim(disposition_reason)<>''), CHECK(disposition_status IN('PENDING','AUTHORISED','REJECTED','APPLIED','CANCELLED')),
 CHECK(authorised_by IS NULL OR authorised_by<>recommended_by),
 CHECK((disposition_status IN('AUTHORISED','APPLIED') AND authorised_by IS NOT NULL AND authorised_at IS NOT NULL) OR disposition_status NOT IN('AUTHORISED','APPLIED'))
);
CREATE TABLE procurement.supplier_discrepancies (
 supplier_discrepancy_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), discrepancy_number varchar(60) UNIQUE NOT NULL,
 goods_receipt_id uuid NOT NULL REFERENCES procurement.goods_receipts(goods_receipt_id) ON DELETE RESTRICT,
 goods_receipt_line_id uuid REFERENCES procurement.goods_receipt_lines(goods_receipt_line_id) ON DELETE RESTRICT,
 purchase_order_line_id uuid REFERENCES procurement.purchase_order_lines(purchase_order_line_id) ON DELETE RESTRICT,
 supplier_organisation_id uuid NOT NULL REFERENCES org.organisations(organisation_id) ON DELETE RESTRICT,
 discrepancy_type varchar(24) NOT NULL, reported_quantity numeric(20,6), estimated_financial_impact numeric(20,4),
 currency_code varchar(3) REFERENCES core.currencies(currency_code) ON DELETE RESTRICT, description text NOT NULL,
 evidence_document_ids uuid[] NOT NULL DEFAULT '{}', discrepancy_status varchar(24) NOT NULL DEFAULT 'OPEN',
 reported_by uuid NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 reported_at timestamptz NOT NULL DEFAULT now(), resolved_at timestamptz,
 resolved_by uuid REFERENCES identity.profiles(user_id) ON DELETE RESTRICT, resolution_summary text,
 CHECK(discrepancy_type IN('SHORT_DELIVERY','OVER_DELIVERY','WRONG_PRODUCT','WRONG_VARIANT','QUALITY_FAILURE','DAMAGE','PACKAGING','DOCUMENTATION','PRICE_VARIANCE','OTHER')),
 CHECK(reported_quantity IS NULL OR reported_quantity>0), CHECK(estimated_financial_impact IS NULL OR estimated_financial_impact>=0),
 CHECK((estimated_financial_impact IS NULL AND currency_code IS NULL) OR (estimated_financial_impact IS NOT NULL AND currency_code IS NOT NULL)),
 CHECK(btrim(description)<>''), CHECK(discrepancy_status IN('OPEN','UNDER_REVIEW','SUPPLIER_NOTIFIED','CREDIT_PENDING','REPLACEMENT_PENDING','RESOLVED','CLOSED','DISPUTED'))
);
CREATE TABLE procurement.supplier_discrepancy_actions (
 discrepancy_action_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 supplier_discrepancy_id uuid NOT NULL REFERENCES procurement.supplier_discrepancies(supplier_discrepancy_id) ON DELETE RESTRICT,
 action_type varchar(24) NOT NULL, action_status varchar(20) NOT NULL DEFAULT 'PROPOSED',
 action_description text NOT NULL, action_quantity numeric(20,6), financial_amount numeric(20,4),
 currency_code varchar(3) REFERENCES core.currencies(currency_code) ON DELETE RESTRICT,
 proposed_by uuid NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 proposed_at timestamptz NOT NULL DEFAULT now(), approved_by uuid REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 approved_at timestamptz, completed_at timestamptz, completion_reference varchar(120),
 CHECK(action_type IN('SUPPLIER_CREDIT','REPLACEMENT_GOODS','RETURN_GOODS','PRICE_ADJUSTMENT','REWORK','WRITE_OFF_RECOMMENDATION','OTHER')),
 CHECK(action_status IN('PROPOSED','PENDING_APPROVAL','APPROVED','REJECTED','IN_PROGRESS','COMPLETED','CANCELLED')),
 CHECK(action_quantity IS NULL OR action_quantity>0), CHECK(financial_amount IS NULL OR financial_amount>=0),
 CHECK((financial_amount IS NULL AND currency_code IS NULL) OR (financial_amount IS NOT NULL AND currency_code IS NOT NULL)),
 CHECK(btrim(action_description)<>''), CHECK(approved_by IS NULL OR approved_by<>proposed_by)
);
CREATE INDEX goods_receipts_po_idx ON procurement.goods_receipts(purchase_order_id,received_at DESC);
CREATE INDEX receipt_lines_po_line_idx ON procurement.goods_receipt_lines(purchase_order_line_id);
CREATE INDEX quality_inspections_receipt_idx ON procurement.quality_inspections(goods_receipt_id,inspection_status);
CREATE INDEX quality_dispositions_status_idx ON procurement.quality_dispositions(disposition_status,recommended_at DESC);
CREATE INDEX supplier_discrepancies_status_idx ON procurement.supplier_discrepancies(discrepancy_status,reported_at DESC);
CREATE OR REPLACE FUNCTION procurement.validate_goods_receipt_supplier() RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
DECLARE v_supplier uuid;
BEGIN
 SELECT supplier_organisation_id INTO v_supplier FROM procurement.purchase_orders WHERE purchase_order_id=NEW.purchase_order_id;
 IF v_supplier IS NULL OR v_supplier<>NEW.supplier_organisation_id THEN RAISE EXCEPTION 'Goods receipt supplier must match purchase order supplier'; END IF;
 RETURN NEW;
END; $$;
CREATE TRIGGER goods_receipt_supplier_match_trg BEFORE INSERT OR UPDATE OF purchase_order_id,supplier_organisation_id ON procurement.goods_receipts FOR EACH ROW EXECUTE FUNCTION procurement.validate_goods_receipt_supplier();
CREATE OR REPLACE FUNCTION procurement.validate_goods_receipt_line_match() RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
DECLARE v_po uuid; v_product uuid; v_variant uuid;
BEGIN
 SELECT purchase_order_id,product_id,product_variant_id INTO v_po,v_product,v_variant FROM procurement.purchase_order_lines WHERE purchase_order_line_id=NEW.purchase_order_line_id;
 IF v_po IS NULL THEN RAISE EXCEPTION 'Purchase order line does not exist'; END IF;
 IF NOT EXISTS(SELECT 1 FROM procurement.goods_receipts gr WHERE gr.goods_receipt_id=NEW.goods_receipt_id AND gr.purchase_order_id=v_po) THEN RAISE EXCEPTION 'Receipt line purchase order must match receipt header'; END IF;
 IF v_product<>NEW.product_id OR v_variant IS DISTINCT FROM NEW.product_variant_id THEN RAISE EXCEPTION 'Received product and variant must match purchase order line'; END IF;
 RETURN NEW;
END; $$;
CREATE TRIGGER goods_receipt_line_match_trg BEFORE INSERT OR UPDATE OF goods_receipt_id,purchase_order_line_id,product_id,product_variant_id ON procurement.goods_receipt_lines FOR EACH ROW EXECUTE FUNCTION procurement.validate_goods_receipt_line_match();
CREATE OR REPLACE FUNCTION procurement.validate_quality_inspection_receipt() RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM procurement.goods_receipt_lines l WHERE l.goods_receipt_line_id=NEW.goods_receipt_line_id AND l.goods_receipt_id=NEW.goods_receipt_id) THEN RAISE EXCEPTION 'Inspection receipt must match its goods receipt'; END IF;
 RETURN NEW;
END; $$;
CREATE TRIGGER quality_inspection_receipt_match_trg BEFORE INSERT OR UPDATE OF goods_receipt_id ON procurement.quality_inspections FOR EACH ROW EXECUTE FUNCTION procurement.validate_quality_inspection_receipt();
CREATE OR REPLACE FUNCTION procurement.validate_quality_inspection_line() RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
DECLARE v_received numeric(20,6);
BEGIN
 SELECT received_quantity INTO v_received FROM procurement.goods_receipt_lines WHERE goods_receipt_line_id=NEW.goods_receipt_line_id;
 IF v_received IS NULL OR NEW.inspected_quantity>v_received THEN RAISE EXCEPTION 'Inspected quantity cannot exceed quantity received'; END IF;
 RETURN NEW;
END; $$;
CREATE TRIGGER quality_inspection_quantity_trg BEFORE INSERT OR UPDATE OF goods_receipt_line_id,inspected_quantity ON procurement.quality_inspection_lines FOR EACH ROW EXECUTE FUNCTION procurement.validate_quality_inspection_line();
DO $$ DECLARE r record; BEGIN FOR r IN SELECT tablename FROM pg_tables WHERE schemaname='procurement' LOOP EXECUTE format('ALTER TABLE procurement.%I ENABLE ROW LEVEL SECURITY',r.tablename); END LOOP; END $$;
REVOKE ALL ON ALL TABLES IN SCHEMA procurement FROM PUBLIC,anon,authenticated;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA procurement FROM PUBLIC,anon,authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA procurement REVOKE ALL ON TABLES FROM PUBLIC,anon,authenticated;
COMMIT;