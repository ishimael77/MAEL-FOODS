-- MAEL FOODS EMS
-- Migration 0048: harden trigger function search paths.
-- All application table references in these functions are schema-qualified;
-- pg_catalog-only resolution prevents search_path object shadowing.

BEGIN;

ALTER FUNCTION catalog.prevent_category_cycle() SET search_path = pg_catalog;
ALTER FUNCTION catalog.set_updated_at() SET search_path = pg_catalog;
ALTER FUNCTION catalog.validate_product_price_history() SET search_path = pg_catalog;
ALTER FUNCTION catalog.validate_product_specification_value() SET search_path = pg_catalog;
ALTER FUNCTION catalog.validate_supplier_product() SET search_path = pg_catalog;
ALTER FUNCTION core.validate_unit_conversion_dimensions() SET search_path = pg_catalog;
ALTER FUNCTION crm.validate_crm_contact_ownership() SET search_path = pg_catalog;
ALTER FUNCTION crm.validate_lead_conversion() SET search_path = pg_catalog;
ALTER FUNCTION documents.prevent_access_event_mutation() SET search_path = pg_catalog;
ALTER FUNCTION documents.prevent_document_version_mutation() SET search_path = pg_catalog;
ALTER FUNCTION identity.set_updated_at() SET search_path = pg_catalog;
ALTER FUNCTION identity.validate_user_role_scope() SET search_path = pg_catalog;
ALTER FUNCTION org.set_updated_at() SET search_path = pg_catalog;
ALTER FUNCTION org.validate_address_geography() SET search_path = pg_catalog;
ALTER FUNCTION org.validate_agreement_signatory() SET search_path = pg_catalog;
ALTER FUNCTION org.validate_organisation_role() SET search_path = pg_catalog;
ALTER FUNCTION org.validate_primary_contact_period() SET search_path = pg_catalog;
ALTER FUNCTION procurement.validate_po_supplier_product() SET search_path = pg_catalog;
ALTER FUNCTION procurement.validate_supplier_role() SET search_path = pg_catalog;
ALTER FUNCTION sales.validate_sales_contact_ownership() SET search_path = pg_catalog;

COMMIT;
