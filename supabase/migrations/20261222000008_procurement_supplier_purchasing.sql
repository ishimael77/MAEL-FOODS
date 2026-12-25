-- MAEL FOODS — Migration 0008
-- Procurement and supplier purchasing
-- Applied to the dedicated MAEL FOODS Supabase project.
BEGIN;
CREATE SCHEMA IF NOT EXISTS procurement;
REVOKE ALL ON SCHEMA procurement FROM PUBLIC,anon,authenticated;

CREATE TABLE procurement.purchase_requisitions (
 requisition_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 requisition_number varchar(60) UNIQUE NOT NULL,
 requested_by uuid NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 department_code varchar(60) NOT NULL,
 requisition_status varchar(24) NOT NULL DEFAULT 'DRAFT',
 required_by_date date, business_justification text NOT NULL,
 currency_code varchar(3) NOT NULL REFERENCES core.currencies(currency_code) ON DELETE RESTRICT,
 estimated_total numeric(20,4) NOT NULL DEFAULT 0,
 submitted_at timestamptz, submitted_by uuid REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 created_at timestamptz NOT NULL DEFAULT now(),
 CHECK(requisition_status IN('DRAFT','SUBMITTED','UNDER_REVIEW','APPROVED','REJECTED','CANCELLED','PARTIALLY_ORDERED','ORDERED')),
 CHECK(estimated_total>=0 AND btrim(business_justification)<>''),
 CHECK(submitted_by IS NULL OR submitted_by<>requested_by)
);
CREATE TABLE procurement.purchase_requisition_lines (
 requisition_line_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 requisition_id uuid NOT NULL REFERENCES procurement.purchase_requisitions(requisition_id) ON DELETE RESTRICT,
 line_number integer NOT NULL, product_id uuid NOT NULL REFERENCES catalog.products(product_id) ON DELETE RESTRICT,
 product_variant_id uuid REFERENCES catalog.product_variants(product_variant_id) ON DELETE RESTRICT,
 requested_quantity numeric(20,6) NOT NULL,
 unit_id uuid NOT NULL REFERENCES core.measurement_units(unit_id) ON DELETE RESTRICT,
 estimated_unit_price numeric(20,4),
 preferred_supplier_organisation_id uuid REFERENCES org.organisations(organisation_id) ON DELETE RESTRICT,
 specification_snapshot jsonb NOT NULL DEFAULT '{}'::jsonb,
 UNIQUE(requisition_id,line_number),
 CHECK(line_number>0 AND requested_quantity>0),
 CHECK(estimated_unit_price IS NULL OR estimated_unit_price>=0)
);
CREATE TABLE procurement.supplier_request_for_quotations (
 rfq_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), rfq_number varchar(60) UNIQUE NOT NULL,
 requisition_id uuid REFERENCES procurement.purchase_requisitions(requisition_id) ON DELETE RESTRICT,
 rfq_status varchar(24) NOT NULL DEFAULT 'DRAFT', issue_date date, response_deadline timestamptz,
 currency_code varchar(3) NOT NULL REFERENCES core.currencies(currency_code) ON DELETE RESTRICT,
 delivery_location_snapshot jsonb, commercial_requirements jsonb NOT NULL DEFAULT '{}'::jsonb,
 created_by uuid NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 created_at timestamptz NOT NULL DEFAULT now(),
 CHECK(rfq_status IN('DRAFT','APPROVED','ISSUED','CLOSED','CANCELLED','AWARDED')),
 CHECK(response_deadline IS NULL OR issue_date IS NULL OR response_deadline::date>=issue_date)
);
CREATE TABLE procurement.rfq_supplier_invitations (
 invitation_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 rfq_id uuid NOT NULL REFERENCES procurement.supplier_request_for_quotations(rfq_id) ON DELETE RESTRICT,
 supplier_organisation_id uuid NOT NULL REFERENCES org.organisations(organisation_id) ON DELETE RESTRICT,
 invitation_status varchar(20) NOT NULL DEFAULT 'INVITED', invited_at timestamptz NOT NULL DEFAULT now(),
 responded_at timestamptz, response_note text, UNIQUE(rfq_id,supplier_organisation_id),
 CHECK(invitation_status IN('INVITED','ACKNOWLEDGED','DECLINED','QUOTED','NO_RESPONSE','WITHDRAWN'))
);
CREATE TABLE procurement.supplier_quotations (
 supplier_quotation_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 supplier_quotation_number varchar(80) NOT NULL,
 supplier_organisation_id uuid NOT NULL REFERENCES org.organisations(organisation_id) ON DELETE RESTRICT,
 rfq_id uuid REFERENCES procurement.supplier_request_for_quotations(rfq_id) ON DELETE RESTRICT,
 currency_code varchar(3) NOT NULL REFERENCES core.currencies(currency_code) ON DELETE RESTRICT,
 quotation_date date NOT NULL, valid_until date,
 quotation_status varchar(20) NOT NULL DEFAULT 'RECEIVED',
 payment_terms_snapshot jsonb NOT NULL DEFAULT '{}'::jsonb,
 delivery_terms_snapshot jsonb NOT NULL DEFAULT '{}'::jsonb,
 supplier_document_id uuid, received_at timestamptz NOT NULL DEFAULT now(),
 recorded_by uuid NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 UNIQUE(supplier_organisation_id,supplier_quotation_number),
 CHECK(valid_until IS NULL OR valid_until>=quotation_date),
 CHECK(quotation_status IN('RECEIVED','UNDER_EVALUATION','SHORTLISTED','ACCEPTED','REJECTED','EXPIRED','WITHDRAWN'))
);
CREATE TABLE procurement.supplier_quotation_lines (
 supplier_quotation_line_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 supplier_quotation_id uuid NOT NULL REFERENCES procurement.supplier_quotations(supplier_quotation_id) ON DELETE RESTRICT,
 line_number integer NOT NULL, requisition_line_id uuid REFERENCES procurement.purchase_requisition_lines(requisition_line_id) ON DELETE RESTRICT,
 product_id uuid NOT NULL REFERENCES catalog.products(product_id) ON DELETE RESTRICT,
 product_variant_id uuid REFERENCES catalog.product_variants(product_variant_id) ON DELETE RESTRICT,
 quoted_quantity numeric(20,6) NOT NULL, unit_id uuid NOT NULL REFERENCES core.measurement_units(unit_id) ON DELETE RESTRICT,
 unit_price numeric(20,4) NOT NULL, tax_amount numeric(20,4) NOT NULL DEFAULT 0,
 freight_amount numeric(20,4) NOT NULL DEFAULT 0, estimated_lead_time_days integer,
 supplier_product_reference_id uuid REFERENCES catalog.supplier_products(supplier_product_id) ON DELETE RESTRICT,
 quality_specification_snapshot jsonb NOT NULL DEFAULT '{}'::jsonb,
 UNIQUE(supplier_quotation_id,line_number),
 CHECK(line_number>0 AND quoted_quantity>0 AND unit_price>=0 AND tax_amount>=0 AND freight_amount>=0),
 CHECK(estimated_lead_time_days IS NULL OR estimated_lead_time_days>=0)
);
CREATE TABLE procurement.supplier_quote_evaluations (
 evaluation_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 supplier_quotation_id uuid NOT NULL REFERENCES procurement.supplier_quotations(supplier_quotation_id) ON DELETE RESTRICT,
 evaluated_by uuid NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 evaluated_at timestamptz NOT NULL DEFAULT now(),
 price_score numeric(8,4), quality_score numeric(8,4), delivery_score numeric(8,4),
 compliance_score numeric(8,4), total_score numeric(8,4),
 recommendation varchar(20) NOT NULL, evaluation_notes text NOT NULL,
 CHECK(price_score IS NULL OR price_score BETWEEN 0 AND 100),
 CHECK(quality_score IS NULL OR quality_score BETWEEN 0 AND 100),
 CHECK(delivery_score IS NULL OR delivery_score BETWEEN 0 AND 100),
 CHECK(compliance_score IS NULL OR compliance_score BETWEEN 0 AND 100),
 CHECK(total_score IS NULL OR total_score BETWEEN 0 AND 100),
 CHECK(recommendation IN('AWARD','SHORTLIST','REJECT','CLARIFICATION') AND btrim(evaluation_notes)<>'')
);
CREATE TABLE procurement.purchase_orders (
 purchase_order_id uuid PRIMARY KEY DEFAULT gen_random_uuid(), purchase_order_number varchar(60) UNIQUE NOT NULL,
 supplier_organisation_id uuid NOT NULL REFERENCES org.organisations(organisation_id) ON DELETE RESTRICT,
 requisition_id uuid REFERENCES procurement.purchase_requisitions(requisition_id) ON DELETE RESTRICT,
 supplier_quotation_id uuid REFERENCES procurement.supplier_quotations(supplier_quotation_id) ON DELETE RESTRICT,
 currency_code varchar(3) NOT NULL REFERENCES core.currencies(currency_code) ON DELETE RESTRICT,
 order_status varchar(24) NOT NULL DEFAULT 'DRAFT', order_date date NOT NULL DEFAULT CURRENT_DATE,
 expected_delivery_date date, payment_terms_snapshot jsonb NOT NULL DEFAULT '{}'::jsonb,
 delivery_terms_snapshot jsonb NOT NULL DEFAULT '{}'::jsonb, supplier_address_snapshot jsonb,
 subtotal numeric(20,4) NOT NULL DEFAULT 0, discount_total numeric(20,4) NOT NULL DEFAULT 0,
 tax_total numeric(20,4) NOT NULL DEFAULT 0, freight_total numeric(20,4) NOT NULL DEFAULT 0,
 grand_total numeric(20,4) NOT NULL DEFAULT 0,
 created_by uuid NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 submitted_at timestamptz, approved_at timestamptz,
 approved_by uuid REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 issued_at timestamptz, closed_at timestamptz,
 CHECK(order_status IN('DRAFT','PENDING_APPROVAL','APPROVED','ISSUED','PARTIALLY_RECEIVED','FULLY_RECEIVED','CANCELLED','CLOSED','ON_HOLD')),
 CHECK(subtotal>=0 AND discount_total>=0 AND tax_total>=0 AND freight_total>=0 AND grand_total>=0),
 CHECK(grand_total=subtotal-discount_total+tax_total+freight_total),
 CHECK(approved_by IS NULL OR approved_by<>created_by),
 CHECK((approved_at IS NULL AND approved_by IS NULL) OR (approved_at IS NOT NULL AND approved_by IS NOT NULL))
);
CREATE TABLE procurement.purchase_order_lines (
 purchase_order_line_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 purchase_order_id uuid NOT NULL REFERENCES procurement.purchase_orders(purchase_order_id) ON DELETE RESTRICT,
 line_number integer NOT NULL,
 requisition_line_id uuid REFERENCES procurement.purchase_requisition_lines(requisition_line_id) ON DELETE RESTRICT,
 supplier_quotation_line_id uuid REFERENCES procurement.supplier_quotation_lines(supplier_quotation_line_id) ON DELETE RESTRICT,
 supplier_product_id uuid REFERENCES catalog.supplier_products(supplier_product_id) ON DELETE RESTRICT,
 product_id uuid NOT NULL REFERENCES catalog.products(product_id) ON DELETE RESTRICT,
 product_variant_id uuid REFERENCES catalog.product_variants(product_variant_id) ON DELETE RESTRICT,
 description_snapshot text NOT NULL, ordered_quantity numeric(20,6) NOT NULL,
 unit_id uuid NOT NULL REFERENCES core.measurement_units(unit_id) ON DELETE RESTRICT,
 unit_price numeric(20,4) NOT NULL, discount_amount numeric(20,4) NOT NULL DEFAULT 0,
 tax_amount numeric(20,4) NOT NULL DEFAULT 0, freight_amount numeric(20,4) NOT NULL DEFAULT 0,
 line_total numeric(20,4) NOT NULL, expected_delivery_date date,
 UNIQUE(purchase_order_id,line_number),
 CHECK(line_number>0 AND ordered_quantity>0 AND unit_price>=0 AND discount_amount>=0 AND tax_amount>=0 AND freight_amount>=0 AND line_total>=0),
 CHECK(line_total=round(ordered_quantity*unit_price-discount_amount+tax_amount+freight_amount,4))
);
CREATE TABLE procurement.purchase_order_amendments (
 amendment_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 purchase_order_id uuid NOT NULL REFERENCES procurement.purchase_orders(purchase_order_id) ON DELETE RESTRICT,
 amendment_number integer NOT NULL, amendment_type varchar(24) NOT NULL, reason text NOT NULL,
 before_snapshot jsonb NOT NULL, proposed_snapshot jsonb NOT NULL,
 amendment_status varchar(20) NOT NULL DEFAULT 'PENDING',
 requested_by uuid NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 requested_at timestamptz NOT NULL DEFAULT now(),
 decided_by uuid REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 decided_at timestamptz, decision_note text,
 UNIQUE(purchase_order_id,amendment_number),
 CHECK(amendment_number>0),
 CHECK(amendment_type IN('QUANTITY','PRICE','DISCOUNT','TAX','FREIGHT','DELIVERY_DATE','PAYMENT_TERMS','CANCELLATION','OTHER')),
 CHECK(amendment_status IN('PENDING','APPROVED','REJECTED','CANCELLED','APPLIED')),
 CHECK(btrim(reason)<>''), CHECK(decided_by IS NULL OR decided_by<>requested_by)
);
CREATE INDEX requisitions_status_date_idx ON procurement.purchase_requisitions(requisition_status,created_at DESC);
CREATE INDEX rfq_status_deadline_idx ON procurement.supplier_request_for_quotations(rfq_status,response_deadline);
CREATE INDEX supplier_quotes_supplier_date_idx ON procurement.supplier_quotations(supplier_organisation_id,quotation_date DESC);
CREATE INDEX purchase_orders_supplier_date_idx ON procurement.purchase_orders(supplier_organisation_id,order_date DESC);
CREATE INDEX purchase_order_lines_product_idx ON procurement.purchase_order_lines(product_id,purchase_order_id);

CREATE OR REPLACE FUNCTION procurement.validate_supplier_role()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF NOT EXISTS (SELECT 1 FROM org.organisation_roles r
  WHERE r.organisation_id=NEW.supplier_organisation_id AND r.role_code='SUPPLIER'
   AND r.role_status='ACTIVE' AND r.effective_from<=CURRENT_DATE
   AND (r.effective_to IS NULL OR r.effective_to>=CURRENT_DATE))
 THEN RAISE EXCEPTION 'Organisation must have an active supplier role'; END IF;
 RETURN NEW;
END; $$;
CREATE TRIGGER supplier_quote_role_trg BEFORE INSERT OR UPDATE OF supplier_organisation_id
 ON procurement.supplier_quotations FOR EACH ROW EXECUTE FUNCTION procurement.validate_supplier_role();
CREATE TRIGGER purchase_order_supplier_role_trg BEFORE INSERT OR UPDATE OF supplier_organisation_id
 ON procurement.purchase_orders FOR EACH ROW EXECUTE FUNCTION procurement.validate_supplier_role();

CREATE OR REPLACE FUNCTION procurement.validate_po_supplier_product()
RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_supplier uuid;
BEGIN
 SELECT supplier_organisation_id INTO v_supplier FROM procurement.purchase_orders WHERE purchase_order_id=NEW.purchase_order_id;
 IF NEW.supplier_product_id IS NOT NULL AND NOT EXISTS(
  SELECT 1 FROM catalog.supplier_products sp WHERE sp.supplier_product_id=NEW.supplier_product_id
   AND sp.supplier_organisation_id=v_supplier AND sp.product_id=NEW.product_id
   AND (sp.product_variant_id IS NULL OR sp.product_variant_id=NEW.product_variant_id)
   AND sp.capability_status='ACTIVE' AND sp.quality_status IN('APPROVED','CONDITIONAL')
   AND sp.effective_from<=CURRENT_DATE AND (sp.effective_to IS NULL OR sp.effective_to>=CURRENT_DATE)
 ) THEN RAISE EXCEPTION 'Supplier product must match supplier, product and active approved capability'; END IF;
 IF NEW.product_variant_id IS NOT NULL AND NOT EXISTS(
  SELECT 1 FROM catalog.product_variants v WHERE v.product_variant_id=NEW.product_variant_id AND v.product_id=NEW.product_id
 ) THEN RAISE EXCEPTION 'Product variant does not belong to product'; END IF;
 RETURN NEW;
END; $$;
CREATE TRIGGER purchase_order_line_supplier_product_trg BEFORE INSERT OR UPDATE OF supplier_product_id,product_id,product_variant_id
 ON procurement.purchase_order_lines FOR EACH ROW EXECUTE FUNCTION procurement.validate_po_supplier_product();

DO $$ DECLARE r record; BEGIN
 FOR r IN SELECT tablename FROM pg_tables WHERE schemaname='procurement'
 LOOP EXECUTE format('ALTER TABLE procurement.%I ENABLE ROW LEVEL SECURITY',r.tablename); END LOOP;
END $$;
REVOKE ALL ON ALL TABLES IN SCHEMA procurement FROM PUBLIC,anon,authenticated;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA procurement FROM PUBLIC,anon,authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA procurement REVOKE ALL ON TABLES FROM PUBLIC,anon,authenticated;
COMMIT;
