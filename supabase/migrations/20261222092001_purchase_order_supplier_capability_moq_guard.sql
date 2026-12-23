-- Enforce the approved supplier capability, MOQ and MOQ unit on purchase-order lines.
CREATE OR REPLACE FUNCTION procurement.enforce_purchase_order_supplier_capability()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'pg_catalog'
AS $function$
DECLARE v_supplier uuid; v_capability catalog.supplier_products%ROWTYPE;
BEGIN
 SELECT supplier_organisation_id INTO v_supplier FROM procurement.purchase_orders WHERE purchase_order_id=NEW.purchase_order_id;
 IF NEW.supplier_product_id IS NULL THEN RAISE EXCEPTION 'Purchase order line must reference an approved supplier-product capability'; END IF;
 SELECT * INTO v_capability FROM catalog.supplier_products sp
 WHERE sp.supplier_product_id=NEW.supplier_product_id AND sp.supplier_organisation_id=v_supplier
 AND sp.product_id=NEW.product_id AND sp.capability_status='ACTIVE'
 AND sp.effective_from<=CURRENT_DATE AND (sp.effective_to IS NULL OR sp.effective_to>=CURRENT_DATE);
 IF NOT FOUND THEN RAISE EXCEPTION 'Purchase order line supplier capability is not active or does not match supplier/product'; END IF;
 IF v_capability.minimum_order_quantity IS NOT NULL THEN
  IF NEW.ordered_quantity<v_capability.minimum_order_quantity THEN
   RAISE EXCEPTION 'Ordered quantity is below supplier minimum order quantity (%)',v_capability.minimum_order_quantity;
  END IF;
  IF NEW.unit_id IS DISTINCT FROM v_capability.minimum_order_unit_id THEN
   RAISE EXCEPTION 'Purchase order unit must match supplier minimum-order unit';
  END IF;
 END IF;
 RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS purchase_order_supplier_capability_guard ON procurement.purchase_order_lines;
CREATE TRIGGER purchase_order_supplier_capability_guard
BEFORE INSERT OR UPDATE OF supplier_product_id,product_id,ordered_quantity,unit_id
ON procurement.purchase_order_lines FOR EACH ROW
EXECUTE FUNCTION procurement.enforce_purchase_order_supplier_capability();