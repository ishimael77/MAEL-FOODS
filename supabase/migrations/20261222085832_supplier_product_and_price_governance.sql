-- MAEL FOODS supplier-product capability and supplier-price governance.
-- Reconstructed from the applied database migration 20261222085832.
-- Depends on the organisation and product-catalogue foundation migrations.

BEGIN;

INSERT INTO identity.permissions
  (permission_code, permission_name, domain_code, resource_code, action_code, permission_description, is_sensitive)
VALUES
 ('catalog.supplier_products.read','View supplier product capabilities','CATALOG','SUPPLIER_PRODUCTS','READ','View supplier product capabilities.',false),
 ('catalog.supplier_products.manage','Submit supplier product capabilities','CATALOG','SUPPLIER_PRODUCTS','MANAGE','Register supplier-product capabilities for independent review.',false),
 ('catalog.supplier_products.review','Review supplier product capabilities','CATALOG','SUPPLIER_PRODUCTS','REVIEW','Approve, conditionally approve, reject, suspend or reactivate supplier capabilities.',true),
 ('catalog.supplier_prices.read','View supplier and market prices','CATALOG','SUPPLIER_PRICES','READ','View supplier cost submissions and market observations.',false),
 ('catalog.supplier_prices.submit','Submit supplier and market prices','CATALOG','SUPPLIER_PRICES','SUBMIT','Submit supplier cost and market reference prices for review.',false),
 ('catalog.supplier_prices.review','Review supplier and market prices','CATALOG','SUPPLIER_PRICES','REVIEW','Approve or reject supplier and market price records.',true)
ON CONFLICT (permission_code) DO UPDATE
SET permission_name=EXCLUDED.permission_name,
    permission_description=EXCLUDED.permission_description,
    is_active=true;

INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r CROSS JOIN identity.permissions p
WHERE r.role_code='PLATFORM_ADMIN'
  AND p.permission_code IN (
   'catalog.supplier_products.read','catalog.supplier_products.manage','catalog.supplier_products.review',
   'catalog.supplier_prices.read','catalog.supplier_prices.submit','catalog.supplier_prices.review')
ON CONFLICT DO NOTHING;

INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r CROSS JOIN identity.permissions p
WHERE r.role_code='MANAGING_DIRECTOR'
  AND p.permission_code IN ('catalog.supplier_products.read','catalog.supplier_products.review','catalog.supplier_prices.read','catalog.supplier_prices.review')
ON CONFLICT DO NOTHING;

INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r CROSS JOIN identity.permissions p
WHERE r.role_code='PROCUREMENT_MANAGER'
  AND p.permission_code IN ('catalog.supplier_products.read','catalog.supplier_products.manage','catalog.supplier_prices.read','catalog.supplier_prices.submit')
ON CONFLICT DO NOTHING;

CREATE TABLE IF NOT EXISTS catalog.supplier_products (
 supplier_product_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 supplier_organisation_id uuid NOT NULL REFERENCES org.organisations(organisation_id) ON DELETE RESTRICT,
 product_id uuid NOT NULL REFERENCES catalog.products(product_id) ON DELETE RESTRICT,
 product_variant_id uuid REFERENCES catalog.product_variants(product_variant_id) ON DELETE RESTRICT,
 supplier_product_code varchar,
 supplier_product_name varchar,
 minimum_order_quantity numeric,
 minimum_order_unit_id uuid REFERENCES core.measurement_units(unit_id) ON DELETE RESTRICT,
 typical_lead_time_days integer,
 capability_status varchar NOT NULL DEFAULT 'PENDING'
   CHECK (capability_status IN ('PENDING','ACTIVE','SUSPENDED','REJECTED','INACTIVE')),
 quality_status varchar NOT NULL DEFAULT 'NOT_ASSESSED'
   CHECK (quality_status IN ('NOT_ASSESSED','PENDING','APPROVED','CONDITIONAL','REJECTED')),
 effective_from date NOT NULL DEFAULT CURRENT_DATE,
 effective_to date,
 verified_at timestamptz,
 verified_by uuid REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 created_at timestamptz NOT NULL DEFAULT now(),
 created_by uuid REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 updated_at timestamptz NOT NULL DEFAULT now(),
 updated_by uuid REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 CONSTRAINT supplier_products_lead_time_ck CHECK (typical_lead_time_days IS NULL OR typical_lead_time_days>=0),
 CONSTRAINT supplier_products_minimum_order_ck CHECK (
  (minimum_order_quantity IS NULL AND minimum_order_unit_id IS NULL) OR
  (minimum_order_quantity IS NOT NULL AND minimum_order_quantity>0 AND minimum_order_unit_id IS NOT NULL)),
 CONSTRAINT supplier_products_valid_dates_ck CHECK (effective_to IS NULL OR effective_to>=effective_from),
 CONSTRAINT supplier_products_verification_pair_ck CHECK (
  (verified_at IS NULL AND verified_by IS NULL) OR (verified_at IS NOT NULL AND verified_by IS NOT NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS supplier_products_base_uq ON catalog.supplier_products(supplier_organisation_id,product_id) WHERE product_variant_id IS NULL;
CREATE UNIQUE INDEX IF NOT EXISTS supplier_products_variant_uq ON catalog.supplier_products(supplier_organisation_id,product_variant_id) WHERE product_variant_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS supplier_products_product_idx ON catalog.supplier_products(product_id);
CREATE INDEX IF NOT EXISTS supplier_products_supplier_idx ON catalog.supplier_products(supplier_organisation_id);
CREATE INDEX IF NOT EXISTS supplier_products_variant_idx ON catalog.supplier_products(product_variant_id) WHERE product_variant_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS catalog.supplier_product_events (
 supplier_product_event_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 supplier_product_id uuid NOT NULL REFERENCES catalog.supplier_products(supplier_product_id) ON DELETE RESTRICT,
 action_code varchar NOT NULL CHECK (action_code IN ('SUBMITTED','APPROVED','CONDITIONALLY_APPROVED','REJECTED','SUSPENDED','REACTIVATED')),
 previous_status varchar,
 new_status varchar NOT NULL,
 reason text NOT NULL,
 actor_user_id uuid NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS supplier_product_events_history_idx ON catalog.supplier_product_events(supplier_product_id,created_at DESC);

ALTER TABLE catalog.product_price_history
 ADD COLUMN IF NOT EXISTS quantity_from numeric,
 ADD COLUMN IF NOT EXISTS quantity_to numeric,
 ADD COLUMN IF NOT EXISTS tax_inclusive boolean,
 ADD COLUMN IF NOT EXISTS payment_terms_snapshot jsonb NOT NULL DEFAULT '{}'::jsonb,
 ADD COLUMN IF NOT EXISTS delivery_terms_snapshot jsonb NOT NULL DEFAULT '{}'::jsonb,
 ADD COLUMN IF NOT EXISTS reviewed_by uuid REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 ADD COLUMN IF NOT EXISTS reviewed_at timestamptz,
 ADD COLUMN IF NOT EXISTS approval_reason text;

DO $migration$
BEGIN
 IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname='product_price_history_quantity_range_ck' AND conrelid='catalog.product_price_history'::regclass) THEN
  ALTER TABLE catalog.product_price_history ADD CONSTRAINT product_price_history_quantity_range_ck
   CHECK ((quantity_from IS NULL OR quantity_from>0) AND (quantity_to IS NULL OR quantity_to>0)
    AND (quantity_from IS NULL OR quantity_to IS NULL OR quantity_to>=quantity_from));
 END IF;
 IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname='product_price_history_review_pair_ck' AND conrelid='catalog.product_price_history'::regclass) THEN
  ALTER TABLE catalog.product_price_history ADD CONSTRAINT product_price_history_review_pair_ck
   CHECK ((reviewed_by IS NULL AND reviewed_at IS NULL) OR (reviewed_by IS NOT NULL AND reviewed_at IS NOT NULL));
 END IF;
END
$migration$;

CREATE TABLE IF NOT EXISTS catalog.product_price_review_events (
 product_price_review_event_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 product_price_history_id uuid NOT NULL REFERENCES catalog.product_price_history(product_price_history_id) ON DELETE RESTRICT,
 decision varchar NOT NULL CHECK (decision IN ('APPROVED','REJECTED')),
 reason text NOT NULL,
 actor_user_id uuid NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS product_price_review_events_history_idx ON catalog.product_price_review_events(product_price_history_id,created_at DESC);

CREATE OR REPLACE FUNCTION catalog.validate_supplier_product()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'pg_catalog'
AS $function$
DECLARE v_role_exists boolean; v_variant_product uuid;
BEGIN
 SELECT EXISTS(SELECT 1 FROM org.organisation_roles r
  WHERE r.organisation_id=NEW.supplier_organisation_id AND r.role_code='SUPPLIER'
   AND r.role_status='ACTIVE' AND r.effective_from<=CURRENT_DATE
   AND (r.effective_to IS NULL OR r.effective_to>=CURRENT_DATE)) INTO v_role_exists;
 IF NOT v_role_exists THEN RAISE EXCEPTION 'Organisation does not have an active SUPPLIER role'; END IF;
 IF NEW.product_variant_id IS NOT NULL THEN
  SELECT product_id INTO v_variant_product FROM catalog.product_variants WHERE product_variant_id=NEW.product_variant_id;
  IF v_variant_product IS NULL THEN RAISE EXCEPTION 'Product variant does not exist'; END IF;
  IF v_variant_product<>NEW.product_id THEN RAISE EXCEPTION 'Supplier product variant does not belong to product'; END IF;
 END IF;
 RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION catalog.validate_product_price_history()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'pg_catalog'
AS $function$
DECLARE v_variant_product uuid; v_supplier_exists boolean;
BEGIN
 IF NEW.product_variant_id IS NOT NULL THEN
  SELECT product_id INTO v_variant_product FROM catalog.product_variants WHERE product_variant_id=NEW.product_variant_id;
  IF v_variant_product IS NULL OR v_variant_product<>NEW.product_id THEN
   RAISE EXCEPTION 'Price history variant does not belong to specified product';
  END IF;
 END IF;
 IF NEW.supplier_organisation_id IS NOT NULL THEN
  SELECT EXISTS(SELECT 1 FROM org.organisation_roles r
   WHERE r.organisation_id=NEW.supplier_organisation_id AND r.role_code='SUPPLIER'
    AND r.role_status='ACTIVE' AND r.effective_from<=CURRENT_DATE
    AND (r.effective_to IS NULL OR r.effective_to>=CURRENT_DATE)) INTO v_supplier_exists;
  IF NOT v_supplier_exists THEN RAISE EXCEPTION 'Price supplier must have an active SUPPLIER role'; END IF;
 END IF;
 RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS supplier_product_validation_trg ON catalog.supplier_products;
CREATE TRIGGER supplier_product_validation_trg BEFORE INSERT OR UPDATE ON catalog.supplier_products
FOR EACH ROW EXECUTE FUNCTION catalog.validate_supplier_product();
DROP TRIGGER IF EXISTS supplier_products_set_updated_at_trg ON catalog.supplier_products;
CREATE TRIGGER supplier_products_set_updated_at_trg BEFORE UPDATE ON catalog.supplier_products
FOR EACH ROW EXECUTE FUNCTION catalog.set_updated_at();
DROP TRIGGER IF EXISTS product_price_history_validation_trg ON catalog.product_price_history;
CREATE TRIGGER product_price_history_validation_trg BEFORE INSERT OR UPDATE ON catalog.product_price_history
FOR EACH ROW EXECUTE FUNCTION catalog.validate_product_price_history();

ALTER TABLE catalog.supplier_products ENABLE ROW LEVEL SECURITY;
ALTER TABLE catalog.supplier_products FORCE ROW LEVEL SECURITY;
ALTER TABLE catalog.supplier_product_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE catalog.supplier_product_events FORCE ROW LEVEL SECURITY;
ALTER TABLE catalog.product_price_review_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE catalog.product_price_review_events FORCE ROW LEVEL SECURITY;
REVOKE ALL ON catalog.supplier_products,catalog.supplier_product_events,catalog.product_price_review_events FROM PUBLIC,anon,authenticated;
REVOKE ALL ON catalog.product_price_history FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.list_supplier_product_pricing()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v jsonb;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS (SELECT 1 FROM public.current_user_permissions(NULL::uuid) p
  WHERE p.permission_code IN ('catalog.supplier_products.read','catalog.supplier_prices.read')) THEN
  RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501';
 END IF;
 SELECT jsonb_build_object(
  'suppliers',COALESCE((SELECT jsonb_agg(jsonb_build_object(
   'organisation_id',o.organisation_id,'legal_name',o.legal_name,'trading_name',o.trading_name,
   'organisation_status',o.organisation_status,'role_status',r.role_status) ORDER BY o.legal_name)
   FROM org.organisations o JOIN org.organisation_roles r ON r.organisation_id=o.organisation_id
   WHERE r.role_code='SUPPLIER'),'[]'::jsonb),
  'products',COALESCE((SELECT jsonb_agg(jsonb_build_object(
   'product_id',p.product_id,'product_code',p.product_code,'product_name',p.product_name,
   'default_unit_id',p.default_unit_id,'unit_name',u.unit_name,'product_status',p.product_status)
   ORDER BY p.product_name) FROM catalog.products p JOIN core.measurement_units u ON u.unit_id=p.default_unit_id
   WHERE p.product_status='ACTIVE'),'[]'::jsonb),
  'supplier_products',COALESCE((SELECT jsonb_agg(jsonb_build_object(
   'supplier_product_id',sp.supplier_product_id,'supplier_organisation_id',sp.supplier_organisation_id,
   'supplier_name',COALESCE(o.trading_name,o.legal_name),'product_id',sp.product_id,
   'product_name',p.product_name,'product_code',p.product_code,'product_variant_id',sp.product_variant_id,
   'supplier_product_code',sp.supplier_product_code,'supplier_product_name',sp.supplier_product_name,
   'minimum_order_quantity',sp.minimum_order_quantity,'minimum_order_unit_id',sp.minimum_order_unit_id,
   'typical_lead_time_days',sp.typical_lead_time_days,'capability_status',sp.capability_status,
   'quality_status',sp.quality_status,'effective_from',sp.effective_from,'effective_to',sp.effective_to)
   ORDER BY o.legal_name,p.product_name) FROM catalog.supplier_products sp
   JOIN org.organisations o ON o.organisation_id=sp.supplier_organisation_id
   JOIN catalog.products p ON p.product_id=sp.product_id),'[]'::jsonb),
  'prices',COALESCE((SELECT jsonb_agg(jsonb_build_object(
   'product_price_history_id',h.product_price_history_id,'product_id',h.product_id,
   'product_name',p.product_name,'supplier_organisation_id',h.supplier_organisation_id,
   'supplier_name',COALESCE(o.trading_name,o.legal_name),'price_type',h.price_type,
   'price_amount',h.price_amount,'currency_code',h.currency_code,'unit_id',h.unit_id,'unit_name',u.unit_name,
   'effective_from',h.effective_from,'effective_to',h.effective_to,'price_source',h.price_source,
   'source_reference',h.source_reference,'approval_status',h.approval_status,'quantity_from',h.quantity_from,
   'quantity_to',h.quantity_to,'tax_inclusive',h.tax_inclusive,'payment_terms_snapshot',h.payment_terms_snapshot,
   'delivery_terms_snapshot',h.delivery_terms_snapshot,'recorded_at',h.recorded_at,'recorded_by',h.recorded_by,
   'reviewed_by',h.reviewed_by,'reviewed_at',h.reviewed_at,'approval_reason',h.approval_reason)
   ORDER BY h.recorded_at DESC) FROM catalog.product_price_history h
   JOIN catalog.products p ON p.product_id=h.product_id JOIN core.measurement_units u ON u.unit_id=h.unit_id
   LEFT JOIN org.organisations o ON o.organisation_id=h.supplier_organisation_id),'[]'::jsonb)
 ) INTO v;
 RETURN v;
END;
$function$;

CREATE OR REPLACE FUNCTION public.create_supplier_product_capability(
 p_supplier_organisation_id uuid,p_product_id uuid,p_product_variant_id uuid DEFAULT NULL,
 p_supplier_product_code text DEFAULT NULL,p_supplier_product_name text DEFAULT NULL,
 p_minimum_order_quantity numeric DEFAULT NULL,p_minimum_order_unit_id uuid DEFAULT NULL,
 p_typical_lead_time_days integer DEFAULT NULL,p_quality_status text DEFAULT 'NOT_ASSESSED',
 p_effective_from date DEFAULT CURRENT_DATE,p_effective_to date DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_id uuid;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='catalog.supplier_products.manage') THEN
  RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM org.organisations o JOIN org.organisation_roles r ON r.organisation_id=o.organisation_id
  WHERE o.organisation_id=p_supplier_organisation_id AND o.organisation_status='ACTIVE'
   AND r.role_code='SUPPLIER' AND r.role_status='ACTIVE') THEN
  RAISE EXCEPTION 'Supplier organisation and supplier role must both be approved and active'; END IF;
 IF NOT EXISTS(SELECT 1 FROM catalog.products WHERE product_id=p_product_id AND product_status='ACTIVE') THEN
  RAISE EXCEPTION 'Product must be active'; END IF;
 IF p_product_variant_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM catalog.product_variants
  WHERE product_variant_id=p_product_variant_id AND product_id=p_product_id AND variant_status='ACTIVE') THEN
  RAISE EXCEPTION 'Variant does not belong to product or is inactive'; END IF;
 IF (p_minimum_order_quantity IS NULL)<>(p_minimum_order_unit_id IS NULL)
  OR (p_minimum_order_quantity IS NOT NULL AND p_minimum_order_quantity<=0) THEN
  RAISE EXCEPTION 'MOQ quantity and unit must be supplied together and quantity must be positive'; END IF;
 IF p_typical_lead_time_days IS NOT NULL AND p_typical_lead_time_days<0 THEN RAISE EXCEPTION 'Lead time cannot be negative'; END IF;
 IF p_quality_status NOT IN ('NOT_ASSESSED','PENDING') THEN RAISE EXCEPTION 'New supplier capability quality status must be NOT_ASSESSED or PENDING'; END IF;
 IF p_effective_to IS NOT NULL AND p_effective_to<p_effective_from THEN RAISE EXCEPTION 'Invalid effective dates'; END IF;
 INSERT INTO catalog.supplier_products(supplier_organisation_id,product_id,product_variant_id,supplier_product_code,
  supplier_product_name,minimum_order_quantity,minimum_order_unit_id,typical_lead_time_days,capability_status,
  quality_status,effective_from,effective_to,created_by,updated_by)
 VALUES(p_supplier_organisation_id,p_product_id,p_product_variant_id,nullif(btrim(p_supplier_product_code),''),
  nullif(btrim(p_supplier_product_name),''),p_minimum_order_quantity,p_minimum_order_unit_id,p_typical_lead_time_days,
  'PENDING',p_quality_status,p_effective_from,p_effective_to,auth.uid(),auth.uid()) RETURNING supplier_product_id INTO v_id;
 INSERT INTO catalog.supplier_product_events(supplier_product_id,action_code,new_status,reason,actor_user_id)
 VALUES(v_id,'SUBMITTED','PENDING','Supplier capability submitted for independent review',auth.uid());
 RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.review_supplier_product_capability(
 p_supplier_product_id uuid,p_decision text,p_quality_status text,p_reason text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_old text; v_new text;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='catalog.supplier_products.review') THEN
  RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 IF nullif(btrim(p_reason),'') IS NULL THEN RAISE EXCEPTION 'Review reason is required'; END IF;
 IF p_decision NOT IN ('APPROVE','CONDITIONAL','REJECT','SUSPEND','REACTIVATE') THEN RAISE EXCEPTION 'Invalid decision'; END IF;
 IF p_quality_status NOT IN ('NOT_ASSESSED','PENDING','APPROVED','CONDITIONAL','REJECTED') THEN RAISE EXCEPTION 'Invalid quality status'; END IF;
 SELECT capability_status INTO v_old FROM catalog.supplier_products WHERE supplier_product_id=p_supplier_product_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Supplier capability not found'; END IF;
 IF EXISTS(SELECT 1 FROM catalog.supplier_products WHERE supplier_product_id=p_supplier_product_id AND created_by=auth.uid()) THEN
  RAISE EXCEPTION 'Maker-checker: creator cannot review own submission' USING ERRCODE='42501'; END IF;
 v_new:=CASE p_decision WHEN 'APPROVE' THEN 'ACTIVE' WHEN 'CONDITIONAL' THEN 'ACTIVE'
  WHEN 'REJECT' THEN 'REJECTED' WHEN 'SUSPEND' THEN 'SUSPENDED' ELSE 'ACTIVE' END;
 IF p_decision='REACTIVATE' AND v_old<>'SUSPENDED' THEN RAISE EXCEPTION 'Only suspended capability can be reactivated'; END IF;
 IF p_decision IN ('APPROVE','CONDITIONAL','REJECT') AND v_old<>'PENDING' THEN RAISE EXCEPTION 'Only pending capability can be reviewed'; END IF;
 UPDATE catalog.supplier_products SET capability_status=v_new,quality_status=p_quality_status,
  verified_at=CASE WHEN p_decision IN ('APPROVE','CONDITIONAL','REACTIVATE') THEN now() ELSE verified_at END,
  verified_by=CASE WHEN p_decision IN ('APPROVE','CONDITIONAL','REACTIVATE') THEN auth.uid() ELSE verified_by END,
  updated_at=now(),updated_by=auth.uid() WHERE supplier_product_id=p_supplier_product_id;
 INSERT INTO catalog.supplier_product_events(supplier_product_id,action_code,previous_status,new_status,reason,actor_user_id)
 VALUES(p_supplier_product_id,CASE p_decision WHEN 'APPROVE' THEN 'APPROVED' WHEN 'CONDITIONAL' THEN 'CONDITIONALLY_APPROVED'
  WHEN 'REJECT' THEN 'REJECTED' WHEN 'SUSPEND' THEN 'SUSPENDED' ELSE 'REACTIVATED' END,
  v_old,v_new,btrim(p_reason),auth.uid());
END;
$function$;

CREATE OR REPLACE FUNCTION public.submit_catalog_price(
 p_product_id uuid,p_product_variant_id uuid,p_price_type text,p_supplier_organisation_id uuid,
 p_price_amount numeric,p_currency_code text,p_unit_id uuid,p_effective_from timestamptz,p_effective_to timestamptz,
 p_price_source text,p_source_reference text,p_quantity_from numeric,p_quantity_to numeric,p_tax_inclusive boolean,
 p_payment_terms jsonb,p_delivery_terms jsonb)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_id uuid;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='catalog.supplier_prices.submit') THEN
  RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 IF p_price_amount IS NULL OR p_price_amount<0 OR p_effective_from IS NULL OR
  (p_effective_to IS NOT NULL AND p_effective_to<p_effective_from) THEN RAISE EXCEPTION 'Invalid amount or effective dates'; END IF;
 IF p_price_type NOT IN ('SUPPLIER_COST','REFERENCE_MARKET') THEN RAISE EXCEPTION 'Only supplier cost and market reference prices may be submitted'; END IF;
 IF p_price_type='SUPPLIER_COST' THEN
  IF p_supplier_organisation_id IS NULL OR p_price_source<>'SUPPLIER_SUBMISSION' THEN
   RAISE EXCEPTION 'Supplier cost must identify a supplier and supplier-submission source'; END IF;
  IF NOT EXISTS(SELECT 1 FROM catalog.supplier_products sp WHERE sp.supplier_organisation_id=p_supplier_organisation_id
   AND sp.product_id=p_product_id AND sp.capability_status='ACTIVE'
   AND (sp.product_variant_id IS NULL OR sp.product_variant_id IS NOT DISTINCT FROM p_product_variant_id)) THEN
   RAISE EXCEPTION 'An active approved supplier-product capability is required'; END IF;
 ELSE
  IF p_supplier_organisation_id IS NOT NULL OR p_price_source<>'MARKET_OBSERVATION' THEN
   RAISE EXCEPTION 'Market observations must not be attributed to a supplier'; END IF;
 END IF;
 IF p_price_source NOT IN ('SUPPLIER_SUBMISSION','MARKET_OBSERVATION') THEN RAISE EXCEPTION 'Invalid price source'; END IF;
 IF (p_quantity_from IS NOT NULL AND p_quantity_from<=0) OR (p_quantity_to IS NOT NULL AND p_quantity_to<=0)
  OR (p_quantity_from IS NOT NULL AND p_quantity_to IS NOT NULL AND p_quantity_to<p_quantity_from) THEN
  RAISE EXCEPTION 'Invalid quantity break range'; END IF;
 INSERT INTO catalog.product_price_history(product_id,product_variant_id,supplier_organisation_id,price_type,price_amount,
  currency_code,unit_id,effective_from,effective_to,price_source,source_reference,approval_status,recorded_by,
  quantity_from,quantity_to,tax_inclusive,payment_terms_snapshot,delivery_terms_snapshot)
 VALUES(p_product_id,p_product_variant_id,p_supplier_organisation_id,p_price_type,p_price_amount,p_currency_code,p_unit_id,
  p_effective_from,p_effective_to,p_price_source,nullif(btrim(p_source_reference),''),'PENDING',auth.uid(),
  p_quantity_from,p_quantity_to,p_tax_inclusive,COALESCE(p_payment_terms,'{}'::jsonb),COALESCE(p_delivery_terms,'{}'::jsonb))
 RETURNING product_price_history_id INTO v_id;
 RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.review_catalog_price(p_product_price_history_id uuid,p_decision text,p_reason text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_creator uuid; v_status text;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='catalog.supplier_prices.review') THEN
  RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 IF p_decision NOT IN ('APPROVE','REJECT') OR nullif(btrim(p_reason),'') IS NULL THEN
  RAISE EXCEPTION 'A valid decision and reason are required'; END IF;
 SELECT recorded_by,approval_status INTO v_creator,v_status FROM catalog.product_price_history
  WHERE product_price_history_id=p_product_price_history_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Price record not found'; END IF;
 IF v_creator IS NULL OR v_creator=auth.uid() THEN
  RAISE EXCEPTION 'Maker-checker: submitter cannot review own price' USING ERRCODE='42501'; END IF;
 IF v_status<>'PENDING' THEN RAISE EXCEPTION 'Only pending price records can be reviewed'; END IF;
 UPDATE catalog.product_price_history SET approval_status=CASE p_decision WHEN 'APPROVE' THEN 'APPROVED' ELSE 'REJECTED' END,
  reviewed_by=auth.uid(),reviewed_at=now(),approval_reason=btrim(p_reason)
  WHERE product_price_history_id=p_product_price_history_id;
 INSERT INTO catalog.product_price_review_events(product_price_history_id,decision,reason,actor_user_id)
 VALUES(p_product_price_history_id,CASE p_decision WHEN 'APPROVE' THEN 'APPROVED' ELSE 'REJECTED' END,btrim(p_reason),auth.uid());
END;
$function$;

REVOKE ALL ON FUNCTION public.list_supplier_product_pricing() FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.create_supplier_product_capability(uuid,uuid,uuid,text,text,numeric,uuid,integer,text,date,date) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.review_supplier_product_capability(uuid,text,text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.submit_catalog_price(uuid,uuid,text,uuid,numeric,text,uuid,timestamptz,timestamptz,text,text,numeric,numeric,boolean,jsonb,jsonb) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.review_catalog_price(uuid,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.list_supplier_product_pricing() TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_supplier_product_capability(uuid,uuid,uuid,text,text,numeric,uuid,integer,text,date,date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.review_supplier_product_capability(uuid,text,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.submit_catalog_price(uuid,uuid,text,uuid,numeric,text,uuid,timestamptz,timestamptz,text,text,numeric,numeric,boolean,jsonb,jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.review_catalog_price(uuid,text,text) TO authenticated;

COMMIT;
