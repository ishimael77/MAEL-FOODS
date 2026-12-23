ALTER TABLE inventory.stock_adjustment_requests
  ADD COLUMN IF NOT EXISTS idempotency_key uuid,
  ADD COLUMN IF NOT EXISTS request_fingerprint text;

CREATE UNIQUE INDEX IF NOT EXISTS stock_adjustment_requests_idempotency_key_uidx
  ON inventory.stock_adjustment_requests(idempotency_key)
  WHERE idempotency_key IS NOT NULL;

CREATE OR REPLACE FUNCTION public.create_inventory_adjustment_request(
  p_stock_scope_id uuid, p_inventory_lot_id uuid, p_adjustment_direction text,
  p_adjustment_quantity numeric, p_reason_code text, p_justification text, p_idempotency_key uuid
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_scope inventory.stock_scopes%ROWTYPE;
  v_lot inventory.inventory_lots%ROWTYPE;
  v_existing inventory.stock_adjustment_requests%ROWTYPE;
  v_fingerprint text;
  v_request_id uuid;
  v_request_number text;
  v_pending_decreases numeric(20,6);
  v_pending_lot_decreases numeric(20,6);
BEGIN
  IF v_actor IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='inventory.stock.adjust') THEN
    RAISE EXCEPTION 'Inventory adjustment permission required' USING ERRCODE='42501';
  END IF;
  IF p_stock_scope_id IS NULL OR p_idempotency_key IS NULL OR p_adjustment_direction IS NULL
     OR p_adjustment_direction NOT IN ('INCREASE','DECREASE')
     OR p_adjustment_quantity IS NULL OR p_adjustment_quantity<=0
     OR nullif(btrim(p_reason_code),'') IS NULL OR nullif(btrim(p_justification),'') IS NULL THEN
    RAISE EXCEPTION 'Valid stock scope, direction, positive quantity, reason, justification and idempotency key are required';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_idempotency_key::text,0));
  v_fingerprint:=md5(concat_ws('|',p_stock_scope_id::text,coalesce(p_inventory_lot_id::text,''),
    p_adjustment_direction,p_adjustment_quantity::text,upper(btrim(p_reason_code)),btrim(p_justification)));
  SELECT * INTO v_existing FROM inventory.stock_adjustment_requests WHERE idempotency_key=p_idempotency_key;
  IF FOUND THEN
    IF v_existing.request_fingerprint IS DISTINCT FROM v_fingerprint THEN
      RAISE EXCEPTION 'Idempotency key reused with different adjustment details';
    END IF;
    RETURN v_existing.stock_adjustment_request_id;
  END IF;
  SELECT * INTO v_scope FROM inventory.stock_scopes WHERE stock_scope_id=p_stock_scope_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Stock scope not found'; END IF;
  IF p_inventory_lot_id IS NOT NULL THEN
    SELECT * INTO v_lot FROM inventory.inventory_lots
    WHERE inventory_lot_id=p_inventory_lot_id AND product_id=v_scope.product_id
      AND product_variant_id IS NOT DISTINCT FROM v_scope.product_variant_id AND warehouse_id=v_scope.warehouse_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Selected lot does not belong to this product and warehouse'; END IF;
  END IF;
  IF p_adjustment_direction='DECREASE' THEN
    SELECT coalesce(sum(adjustment_quantity),0) INTO v_pending_decreases
    FROM inventory.stock_adjustment_requests WHERE stock_scope_id=p_stock_scope_id
      AND adjustment_direction='DECREASE' AND request_status IN ('PENDING','APPROVED');
    IF p_adjustment_quantity+v_pending_decreases>v_scope.available_quantity THEN
      RAISE EXCEPTION 'Adjustment plus pending approved requests exceeds unreserved, non-quarantined available stock';
    END IF;
    IF p_inventory_lot_id IS NOT NULL THEN
      SELECT coalesce(sum(adjustment_quantity),0) INTO v_pending_lot_decreases
      FROM inventory.stock_adjustment_requests WHERE stock_scope_id=p_stock_scope_id AND inventory_lot_id=p_inventory_lot_id
        AND adjustment_direction='DECREASE' AND request_status IN ('PENDING','APPROVED');
      IF p_adjustment_quantity+v_pending_lot_decreases>(
        SELECT coalesce(sum(on_hand_quantity-reserved_quantity-quarantined_quantity),0)
        FROM inventory.lot_balances WHERE inventory_lot_id=p_inventory_lot_id
      ) THEN RAISE EXCEPTION 'Adjustment plus pending requests exceeds available quantity in the selected lot'; END IF;
    END IF;
  END IF;
  v_request_number:='ADJ-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,16));
  INSERT INTO inventory.stock_adjustment_requests(request_number,stock_scope_id,inventory_lot_id,adjustment_direction,
    adjustment_quantity,reason_code,justification,request_status,requested_by,idempotency_key,request_fingerprint)
  VALUES(v_request_number,p_stock_scope_id,p_inventory_lot_id,p_adjustment_direction,p_adjustment_quantity,
    upper(btrim(p_reason_code)),btrim(p_justification),'PENDING',v_actor,p_idempotency_key,v_fingerprint)
  RETURNING stock_adjustment_request_id INTO v_request_id;
  RETURN v_request_id;
END;
$function$;
CREATE OR REPLACE FUNCTION public.list_inventory_adjustment_requests()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE v_result jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.current_user_permissions(NULL::uuid) p
    WHERE p.permission_code IN ('inventory.stock.read','inventory.stock.adjust')
  ) THEN
    RAISE EXCEPTION 'Inventory read permission required' USING ERRCODE = '42501';
  END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'stock_adjustment_request_id',r.stock_adjustment_request_id,
    'request_number',r.request_number,
    'product_name',p.product_name,
    'warehouse_name',w.warehouse_name,
    'lot_code',l.lot_code,
    'adjustment_direction',r.adjustment_direction,
    'adjustment_quantity',r.adjustment_quantity,
    'reason_code',r.reason_code,
    'justification',r.justification,
    'request_status',r.request_status,
    'requested_at',r.requested_at,
    'approved_at',r.approved_at
  ) ORDER BY r.requested_at DESC),'[]'::jsonb)
  INTO v_result
  FROM inventory.stock_adjustment_requests r
  JOIN inventory.stock_scopes s ON s.stock_scope_id=r.stock_scope_id
  JOIN catalog.products p ON p.product_id=s.product_id
  JOIN logistics.warehouses w ON w.warehouse_id=s.warehouse_id
  LEFT JOIN inventory.inventory_lots l ON l.inventory_lot_id=r.inventory_lot_id;
  RETURN v_result;
END;
$function$;

REVOKE ALL ON FUNCTION public.create_inventory_adjustment_request(uuid,uuid,text,numeric,text,text,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_inventory_adjustment_request(uuid,uuid,text,numeric,text,text,uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.list_inventory_adjustment_requests() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_inventory_adjustment_requests() TO authenticated;
