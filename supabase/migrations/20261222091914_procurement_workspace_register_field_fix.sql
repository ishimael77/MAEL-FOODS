-- Correct the purchase-order register JSON field name. The PO table records
-- created_by, not a created_at timestamp column.
DO $$
DECLARE v_definition text;
BEGIN
 SELECT pg_get_functiondef('public.list_procurement_workspace()'::regprocedure) INTO v_definition;
 v_definition:=replace(v_definition,'''created_at'',po.created_by','''created_by'',po.created_by');
 EXECUTE v_definition;
END $$;