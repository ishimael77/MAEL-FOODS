-- MAEL FOODS EMS
-- Migration 0049: close the final mutable search_path warning.
BEGIN;
ALTER FUNCTION sales.validate_sales_product_variant() SET search_path = pg_catalog;
COMMIT;
