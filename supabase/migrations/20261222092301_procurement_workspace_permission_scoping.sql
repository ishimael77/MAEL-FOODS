-- Scope procurement workspace payloads by each user's read permissions.
DO $migration$
DECLARE v_definition text;
BEGIN
 SELECT pg_get_functiondef('public.list_procurement_workspace()'::regprocedure) INTO v_definition;
 v_definition:=replace(v_definition,'DECLARE v_result jsonb;','DECLARE v_result jsonb; v_can_po_read boolean; v_can_req_read boolean; v_can_supplier_cost boolean; v_can_supplier_capability boolean;');
 v_definition:=replace(v_definition,'BEGIN
 IF auth.uid() IS NULL THEN','BEGIN
 v_can_po_read:=EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code=''procurement.purchase_orders.read'');
 v_can_req_read:=EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code=''procurement.purchase_requisitions.read'');
 v_can_supplier_cost:=v_can_po_read OR EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code=''catalog.supplier_prices.read'');
 v_can_supplier_capability:=v_can_po_read OR EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code=''catalog.supplier_products.read'');
 IF auth.uid() IS NULL THEN');
 v_definition:=replace(v_definition,' RETURN v_result;',' IF NOT v_can_po_read THEN v_result:=jsonb_set(v_result,''{purchase_orders}'',''[]''::jsonb); END IF;
 IF NOT v_can_req_read THEN v_result:=jsonb_set(v_result,''{requisitions}'',''[]''::jsonb); END IF;
 IF NOT v_can_supplier_cost THEN v_result:=jsonb_set(v_result,''{approved_prices}'',''[]''::jsonb); END IF;
 IF NOT v_can_supplier_capability THEN v_result:=jsonb_set(v_result,''{supplier_products}'',''[]''::jsonb); END IF;
 RETURN v_result;');
 EXECUTE v_definition;
END
$migration$;