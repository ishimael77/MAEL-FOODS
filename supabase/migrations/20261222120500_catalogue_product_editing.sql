-- Controlled edits to unactivated catalogue products only.
CREATE OR REPLACE FUNCTION public.update_catalog_product(
  p_product_id uuid,
  p_product_category_id uuid,
  p_product_name text,
  p_product_description text,
  p_default_unit_id uuid,
  p_is_perishable boolean,
  p_requires_expiry boolean,
  p_requires_lot_tracking boolean,
  p_requires_quality_inspection boolean,
  p_reason text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_old jsonb;
  v_status text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.current_user_permissions(NULL::uuid) p
    WHERE p.permission_code = 'catalog.products.update'
  ) THEN
    RAISE EXCEPTION 'Permission denied: catalog.products.update' USING ERRCODE = '42501';
  END IF;
  IF nullif(btrim(p_reason),'') IS NULL THEN
    RAISE EXCEPTION 'A reason is required for product master-data changes';
  END IF;
  IF nullif(btrim(p_product_name),'') IS NULL THEN
    RAISE EXCEPTION 'Product name is required';
  END IF;
  IF p_requires_expiry AND NOT p_is_perishable THEN
    RAISE EXCEPTION 'Expiry tracking is only valid for perishable products';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM catalog.product_categories c
    WHERE c.product_category_id=p_product_category_id AND c.is_active=true
  ) THEN
    RAISE EXCEPTION 'Product category does not exist or is inactive';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM core.measurement_units u
    WHERE u.unit_id=p_default_unit_id AND u.is_active=true
  ) THEN
    RAISE EXCEPTION 'Default measurement unit does not exist or is inactive';
  END IF;

  SELECT jsonb_build_object(
    'product_category_id',product_category_id,
    'product_name',product_name,
    'product_description',product_description,
    'default_unit_id',default_unit_id,
    'is_perishable',is_perishable,
    'requires_expiry',requires_expiry,
    'requires_lot_tracking',requires_lot_tracking,
    'requires_quality_inspection',requires_quality_inspection
  ), product_status
  INTO v_old,v_status
  FROM catalog.products
  WHERE product_id=p_product_id
  FOR UPDATE;

  IF NOT FOUND THEN RAISE EXCEPTION 'Product not found'; END IF;
  IF v_status NOT IN ('DRAFT','INACTIVE') THEN
    RAISE EXCEPTION 'Only draft or inactive products can be edited. Active products require controlled change management.';
  END IF;

  UPDATE catalog.products
  SET product_category_id=p_product_category_id,
      product_name=btrim(p_product_name),
      product_description=nullif(btrim(p_product_description),''),
      default_unit_id=p_default_unit_id,
      is_perishable=p_is_perishable,
      requires_expiry=p_requires_expiry,
      requires_lot_tracking=p_requires_lot_tracking,
      requires_quality_inspection=p_requires_quality_inspection,
      updated_at=now(),
      updated_by=auth.uid()
  WHERE product_id=p_product_id;

  INSERT INTO catalog.product_catalog_events(
    product_id,event_type,previous_status,new_status,event_reason,event_payload,actor_user_id
  ) VALUES (
    p_product_id,'PRODUCT_UPDATED',v_status,v_status,btrim(p_reason),
    jsonb_build_object('before',v_old,'after',jsonb_build_object(
      'product_category_id',p_product_category_id,
      'product_name',btrim(p_product_name),
      'product_description',nullif(btrim(p_product_description),''),
      'default_unit_id',p_default_unit_id,
      'is_perishable',p_is_perishable,
      'requires_expiry',p_requires_expiry,
      'requires_lot_tracking',p_requires_lot_tracking,
      'requires_quality_inspection',p_requires_quality_inspection
    )),auth.uid()
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.update_catalog_product(uuid,uuid,text,text,uuid,boolean,boolean,boolean,boolean,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.update_catalog_product(uuid,uuid,text,text,uuid,boolean,boolean,boolean,boolean,text) TO authenticated;
