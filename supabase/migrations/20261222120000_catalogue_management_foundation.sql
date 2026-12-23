-- MAEL FOODS Product Catalogue Management Foundation
-- Controlled RPC boundary; catalog tables remain inaccessible to direct browser writes.

BEGIN;

INSERT INTO identity.permissions
  (permission_code, permission_name, domain_code, resource_code, action_code, permission_description, is_sensitive)
VALUES
  ('catalog.categories.read', 'View product categories', 'CATALOG', 'CATEGORIES', 'READ', 'View product category hierarchy and active units.', false),
  ('catalog.categories.manage', 'Manage product categories', 'CATALOG', 'CATEGORIES', 'MANAGE', 'Create and maintain product categories.', false),
  ('catalog.products.create', 'Create products', 'CATALOG', 'PRODUCTS', 'CREATE', 'Register products in draft status.', false),
  ('catalog.products.update', 'Update products', 'CATALOG', 'PRODUCTS', 'UPDATE', 'Update product master data and non-activation status.', false),
  ('catalog.products.approve', 'Approve products', 'CATALOG', 'PRODUCTS', 'APPROVE', 'Activate products after independent review.', false)
ON CONFLICT (permission_code) DO UPDATE
SET permission_name = EXCLUDED.permission_name,
    permission_description = EXCLUDED.permission_description,
    is_active = true;

INSERT INTO identity.role_permissions (role_id, permission_id)
SELECT r.role_id, p.permission_id
FROM identity.roles r
JOIN identity.permissions p
  ON p.permission_code IN (
    'catalog.categories.read',
    'catalog.categories.manage',
    'catalog.products.read',
    'catalog.products.create',
    'catalog.products.update',
    'catalog.products.approve'
  )
WHERE r.role_code = 'PLATFORM_ADMIN'
ON CONFLICT DO NOTHING;

INSERT INTO identity.role_permissions (role_id, permission_id)
SELECT r.role_id, p.permission_id
FROM identity.roles r
JOIN identity.permissions p
  ON p.permission_code IN ('catalog.categories.read','catalog.products.read','catalog.products.approve')
WHERE r.role_code = 'MANAGING_DIRECTOR'
ON CONFLICT DO NOTHING;

INSERT INTO identity.role_permissions (role_id, permission_id)
SELECT r.role_id, p.permission_id
FROM identity.roles r
JOIN identity.permissions p
  ON p.permission_code IN ('catalog.categories.read','catalog.products.read')
WHERE r.role_code = 'INTERNAL_AUDITOR'
ON CONFLICT DO NOTHING;

CREATE TABLE IF NOT EXISTS catalog.product_catalog_events (
  product_catalog_event_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  product_id uuid NOT NULL REFERENCES catalog.products(product_id) ON DELETE RESTRICT,
  event_type varchar(40) NOT NULL,
  previous_status varchar(20),
  new_status varchar(20),
  event_reason text,
  event_payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  actor_user_id uuid NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  occurred_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT product_catalog_events_type_ck
    CHECK (event_type IN ('PRODUCT_CREATED','PRODUCT_ACTIVATED','PRODUCT_DEACTIVATED','PRODUCT_DISCONTINUED','PRODUCT_ARCHIVED','PRODUCT_UPDATED')),
  CONSTRAINT product_catalog_events_reason_ck
    CHECK (event_type = 'PRODUCT_CREATED' OR nullif(btrim(event_reason),'') IS NOT NULL)
);

CREATE INDEX IF NOT EXISTS product_catalog_events_product_time_idx
  ON catalog.product_catalog_events(product_id, occurred_at DESC);

ALTER TABLE catalog.product_catalog_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE catalog.product_catalog_events FORCE ROW LEVEL SECURITY;
REVOKE ALL ON catalog.product_catalog_events FROM PUBLIC, anon, authenticated;

REVOKE ALL ON catalog.product_categories FROM PUBLIC, anon, authenticated;
REVOKE ALL ON catalog.products FROM PUBLIC, anon, authenticated;
REVOKE ALL ON catalog.product_variants FROM PUBLIC, anon, authenticated;
REVOKE ALL ON catalog.product_specification_definitions FROM PUBLIC, anon, authenticated;
REVOKE ALL ON catalog.product_specification_values FROM PUBLIC, anon, authenticated;
REVOKE ALL ON catalog.product_price_history FROM PUBLIC, anon, authenticated;
REVOKE ALL ON catalog.supplier_products FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.list_catalog_reference_data()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_categories jsonb;
  v_units jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.current_user_permissions(NULL::uuid) p
    WHERE p.permission_code IN ('catalog.categories.read','catalog.products.read')
  ) THEN
    RAISE EXCEPTION 'Permission denied: catalogue reference read' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'product_category_id', c.product_category_id,
    'parent_category_id', c.parent_category_id,
    'category_code', c.category_code,
    'category_name', c.category_name,
    'category_description', c.category_description,
    'display_order', c.display_order,
    'is_active', c.is_active
  ) ORDER BY c.display_order, c.category_name), '[]'::jsonb)
  INTO v_categories
  FROM catalog.product_categories c;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'unit_id', u.unit_id,
    'unit_code', u.unit_code,
    'unit_name', u.unit_name,
    'unit_symbol', u.unit_symbol,
    'dimension_code', u.dimension_code,
    'decimal_precision', u.decimal_precision
  ) ORDER BY u.dimension_code, u.unit_name), '[]'::jsonb)
  INTO v_units
  FROM core.measurement_units u
  WHERE u.is_active = true;

  RETURN jsonb_build_object('categories',v_categories,'units',v_units);
END;
$function$;

CREATE OR REPLACE FUNCTION public.list_catalog_products()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_result jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.current_user_permissions(NULL::uuid) p
    WHERE p.permission_code = 'catalog.products.read'
  ) THEN
    RAISE EXCEPTION 'Permission denied: catalog.products.read' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'product_id', p.product_id,
      'product_category_id', p.product_category_id,
      'category_name', c.category_name,
      'product_code', p.product_code,
      'product_name', p.product_name,
      'product_description', p.product_description,
      'product_type', p.product_type,
      'default_unit_id', p.default_unit_id,
      'unit_name', u.unit_name,
      'unit_symbol', u.unit_symbol,
      'is_perishable', p.is_perishable,
      'requires_expiry', p.requires_expiry,
      'requires_lot_tracking', p.requires_lot_tracking,
      'requires_quality_inspection', p.requires_quality_inspection,
      'product_status', p.product_status,
      'created_at', p.created_at,
      'created_by', p.created_by,
      'updated_at', p.updated_at,
      'variants', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'product_variant_id', v.product_variant_id,
          'variant_code', v.variant_code,
          'variant_name', v.variant_name,
          'packaging_quantity', v.packaging_quantity,
          'packaging_unit_id', v.packaging_unit_id,
          'packaging_unit_name', pu.unit_name,
          'packaging_unit_symbol', pu.unit_symbol,
          'barcode', v.barcode,
          'is_default', v.is_default,
          'variant_status', v.variant_status
        ) ORDER BY v.is_default DESC, v.variant_name)
        FROM catalog.product_variants v
        LEFT JOIN core.measurement_units pu ON pu.unit_id = v.packaging_unit_id
        WHERE v.product_id = p.product_id
      ), '[]'::jsonb)
    ) ORDER BY p.created_at DESC
  ), '[]'::jsonb)
  INTO v_result
  FROM catalog.products p
  JOIN catalog.product_categories c ON c.product_category_id = p.product_category_id
  JOIN core.measurement_units u ON u.unit_id = p.default_unit_id;

  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.create_product_category(
  p_category_code text,
  p_category_name text,
  p_parent_category_id uuid DEFAULT NULL,
  p_category_description text DEFAULT NULL,
  p_display_order integer DEFAULT 0
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.current_user_permissions(NULL::uuid) p
    WHERE p.permission_code = 'catalog.categories.manage'
  ) THEN
    RAISE EXCEPTION 'Permission denied: catalog.categories.manage' USING ERRCODE = '42501';
  END IF;
  IF p_category_code IS NULL OR btrim(p_category_code) !~ '^[A-Za-z0-9][A-Za-z0-9_-]{1,39}$' THEN
    RAISE EXCEPTION 'Category code must be 2-40 letters, numbers, underscores or hyphens';
  END IF;
  IF p_category_name IS NULL OR btrim(p_category_name) = '' THEN
    RAISE EXCEPTION 'Category name is required';
  END IF;
  IF p_display_order < 0 THEN
    RAISE EXCEPTION 'Display order cannot be negative';
  END IF;
  IF p_parent_category_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM catalog.product_categories c
    WHERE c.product_category_id = p_parent_category_id AND c.is_active = true
  ) THEN
    RAISE EXCEPTION 'Parent category does not exist or is inactive';
  END IF;

  INSERT INTO catalog.product_categories
    (parent_category_id, category_code, category_name, category_description, display_order, created_by)
  VALUES
    (p_parent_category_id, upper(btrim(p_category_code)), btrim(p_category_name),
     nullif(btrim(p_category_description),''), p_display_order, auth.uid())
  RETURNING product_category_id INTO v_id;
  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.create_catalog_product(
  p_product_category_id uuid,
  p_product_code text,
  p_product_name text,
  p_product_description text,
  p_default_unit_id uuid,
  p_is_perishable boolean,
  p_requires_expiry boolean,
  p_requires_lot_tracking boolean,
  p_requires_quality_inspection boolean,
  p_default_variant_name text DEFAULT NULL,
  p_packaging_quantity numeric DEFAULT NULL,
  p_packaging_unit_id uuid DEFAULT NULL,
  p_barcode text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_product_id uuid;
  v_variant_id uuid;
  v_code text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.current_user_permissions(NULL::uuid) p
    WHERE p.permission_code = 'catalog.products.create'
  ) THEN
    RAISE EXCEPTION 'Permission denied: catalog.products.create' USING ERRCODE = '42501';
  END IF;
  IF p_product_code IS NULL OR btrim(p_product_code) !~ '^[A-Za-z0-9][A-Za-z0-9_-]{1,49}$' THEN
    RAISE EXCEPTION 'Product code must be 2-50 letters, numbers, underscores or hyphens';
  END IF;
  IF p_product_name IS NULL OR btrim(p_product_name) = '' THEN
    RAISE EXCEPTION 'Product name is required';
  END IF;
  IF p_requires_expiry AND NOT p_is_perishable THEN
    RAISE EXCEPTION 'Expiry tracking is only valid for perishable products';
  END IF;
  IF (p_packaging_quantity IS NULL) <> (p_packaging_unit_id IS NULL) THEN
    RAISE EXCEPTION 'Packaging quantity and packaging unit must be supplied together';
  END IF;
  IF p_packaging_quantity IS NOT NULL AND p_packaging_quantity <= 0 THEN
    RAISE EXCEPTION 'Packaging quantity must be greater than zero';
  END IF;
  IF p_default_variant_name IS NULL AND (p_packaging_quantity IS NOT NULL OR p_barcode IS NOT NULL) THEN
    RAISE EXCEPTION 'A variant name is required when packaging or barcode details are supplied';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM catalog.product_categories c
    WHERE c.product_category_id = p_product_category_id AND c.is_active = true
  ) THEN
    RAISE EXCEPTION 'Product category does not exist or is inactive';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM core.measurement_units u
    WHERE u.unit_id = p_default_unit_id AND u.is_active = true
  ) THEN
    RAISE EXCEPTION 'Default measurement unit does not exist or is inactive';
  END IF;
  IF p_packaging_unit_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM core.measurement_units u
    WHERE u.unit_id = p_packaging_unit_id AND u.is_active = true
  ) THEN
    RAISE EXCEPTION 'Packaging measurement unit does not exist or is inactive';
  END IF;

  v_code := upper(btrim(p_product_code));
  INSERT INTO catalog.products (
    product_category_id, product_code, product_name, product_description,
    product_type, default_unit_id, is_perishable, requires_expiry,
    requires_lot_tracking, requires_quality_inspection, product_status, created_by, updated_by
  ) VALUES (
    p_product_category_id, v_code, btrim(p_product_name),
    nullif(btrim(p_product_description),''), 'PHYSICAL', p_default_unit_id,
    p_is_perishable, p_requires_expiry, p_requires_lot_tracking,
    p_requires_quality_inspection, 'DRAFT', auth.uid(), auth.uid()
  ) RETURNING product_id INTO v_product_id;

  IF nullif(btrim(p_default_variant_name),'') IS NOT NULL THEN
    INSERT INTO catalog.product_variants (
      product_id, variant_code, variant_name, packaging_quantity,
      packaging_unit_id, barcode, is_default, variant_status, created_by, updated_by
    ) VALUES (
      v_product_id, v_code || '-V1', btrim(p_default_variant_name),
      p_packaging_quantity, p_packaging_unit_id, nullif(btrim(p_barcode),''),
      true, 'ACTIVE', auth.uid(), auth.uid()
    ) RETURNING product_variant_id INTO v_variant_id;
  END IF;

  INSERT INTO catalog.product_catalog_events (
    product_id, event_type, previous_status, new_status, event_payload, actor_user_id
  ) VALUES (
    v_product_id, 'PRODUCT_CREATED', NULL, 'DRAFT',
    jsonb_build_object('product_code',v_code,'product_name',btrim(p_product_name)),
    auth.uid()
  );

  RETURN jsonb_build_object(
    'product_id',v_product_id,
    'product_variant_id',v_variant_id,
    'product_code',v_code,
    'product_status','DRAFT'
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.activate_catalog_product(
  p_product_id uuid,
  p_reason text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_creator uuid;
  v_status text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.current_user_permissions(NULL::uuid) p
    WHERE p.permission_code = 'catalog.products.approve'
  ) THEN
    RAISE EXCEPTION 'Permission denied: catalog.products.approve' USING ERRCODE = '42501';
  END IF;
  IF nullif(btrim(p_reason),'') IS NULL THEN
    RAISE EXCEPTION 'Approval reason is required';
  END IF;

  SELECT created_by, product_status INTO v_creator, v_status
  FROM catalog.products WHERE product_id = p_product_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Product not found'; END IF;
  IF v_creator IS NULL OR v_creator = auth.uid() THEN
    RAISE EXCEPTION 'Maker-checker control: the product creator cannot approve activation' USING ERRCODE = '42501';
  END IF;
  IF v_status <> 'DRAFT' THEN
    RAISE EXCEPTION 'Only draft products can be activated';
  END IF;

  UPDATE catalog.products
  SET product_status = 'ACTIVE', updated_at = now(), updated_by = auth.uid()
  WHERE product_id = p_product_id;

  INSERT INTO catalog.product_catalog_events (
    product_id,event_type,previous_status,new_status,event_reason,actor_user_id
  ) VALUES (
    p_product_id,'PRODUCT_ACTIVATED',v_status,'ACTIVE',btrim(p_reason),auth.uid()
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.update_catalog_product_status(
  p_product_id uuid,
  p_new_status text,
  p_reason text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_old_status text;
  v_event text;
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
  IF p_new_status NOT IN ('INACTIVE','DISCONTINUED','ARCHIVED') THEN
    RAISE EXCEPTION 'Status change must be INACTIVE, DISCONTINUED or ARCHIVED';
  END IF;
  IF nullif(btrim(p_reason),'') IS NULL THEN
    RAISE EXCEPTION 'A reason is required for product status changes';
  END IF;

  SELECT product_status INTO v_old_status
  FROM catalog.products WHERE product_id = p_product_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Product not found'; END IF;
  IF v_old_status = 'ARCHIVED' THEN RAISE EXCEPTION 'Archived products cannot be changed'; END IF;

  UPDATE catalog.products
  SET product_status = p_new_status, updated_at = now(), updated_by = auth.uid()
  WHERE product_id = p_product_id;

  v_event := CASE p_new_status
    WHEN 'INACTIVE' THEN 'PRODUCT_DEACTIVATED'
    WHEN 'DISCONTINUED' THEN 'PRODUCT_DISCONTINUED'
    ELSE 'PRODUCT_ARCHIVED'
  END;
  INSERT INTO catalog.product_catalog_events (
    product_id,event_type,previous_status,new_status,event_reason,actor_user_id
  ) VALUES (p_product_id,v_event,v_old_status,p_new_status,btrim(p_reason),auth.uid());
END;
$function$;

REVOKE ALL ON FUNCTION public.list_catalog_reference_data() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.list_catalog_products() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.create_product_category(text,text,uuid,text,integer) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.create_catalog_product(uuid,text,text,text,uuid,boolean,boolean,boolean,boolean,text,numeric,uuid,text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.activate_catalog_product(uuid,text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.update_catalog_product_status(uuid,text,text) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.list_catalog_reference_data() TO authenticated;
GRANT EXECUTE ON FUNCTION public.list_catalog_products() TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_product_category(text,text,uuid,text,integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_catalog_product(uuid,text,text,text,uuid,boolean,boolean,boolean,boolean,text,numeric,uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.activate_catalog_product(uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_catalog_product_status(uuid,text,text) TO authenticated;

COMMIT;
