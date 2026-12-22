-- Require purchase order lines to be inserted, updated or deleted only while the PO is a draft.
DROP TRIGGER IF EXISTS purchase_order_line_immutability_guard ON procurement.purchase_order_lines;
CREATE TRIGGER purchase_order_line_immutability_guard
BEFORE INSERT OR UPDATE OR DELETE ON procurement.purchase_order_lines
FOR EACH ROW EXECUTE FUNCTION procurement.guard_purchase_order_line_immutability();