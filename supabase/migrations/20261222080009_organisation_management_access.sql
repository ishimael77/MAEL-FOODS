-- MAEL FOODS: controlled organisation-management API
-- Browser clients receive no direct table write privileges. Reads and creation
-- are mediated by authenticated, permission-checked SECURITY DEFINER functions.

INSERT INTO identity.role_permissions (role_id, permission_id, granted_at, granted_by)
SELECT
  'f015482a-4335-439e-8506-0d8a2d5491c1'::uuid,
  p.permission_id,
  now(),
  NULL
FROM identity.permissions AS p
WHERE p.permission_code IN (
  'org.organisations.read',
  'org.organisations.create',
  'org.organisations.update'
)
ON CONFLICT (role_id, permission_id) DO NOTHING;

CREATE OR REPLACE FUNCTION public.list_organisations()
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
    SELECT 1
    FROM public.current_user_permissions(NULL::uuid) AS permission
    WHERE permission.permission_code = 'org.organisations.read'
  ) THEN
    RAISE EXCEPTION 'Permission denied: org.organisations.read' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'organisation_id', o.organisation_id,
        'organisation_code', o.organisation_code,
        'legal_name', o.legal_name,
        'trading_name', o.trading_name,
        'organisation_type', o.organisation_type,
        'legal_form', o.legal_form,
        'registration_number', o.registration_number,
        'tax_identification_number', o.tax_identification_number,
        'website_url', o.website_url,
        'organisation_status', o.organisation_status,
        'created_at', o.created_at,
        'roles', COALESCE((
          SELECT jsonb_agg(
            jsonb_build_object('role_code', r.role_code, 'role_status', r.role_status)
            ORDER BY r.role_code
          )
          FROM org.organisation_roles AS r
          WHERE r.organisation_id = o.organisation_id
        ), '[]'::jsonb),
        'primary_contact', (
          SELECT jsonb_build_object(
            'contact_name', c.contact_name,
            'email_address', c.email_address,
            'phone_number', c.phone_number
          )
          FROM org.organisation_contacts AS c
          WHERE c.organisation_id = o.organisation_id
            AND c.is_primary = TRUE
            AND c.contact_status = 'ACTIVE'
          ORDER BY c.created_at
          LIMIT 1
        ),
        'contact_count', (
          SELECT count(*)::integer
          FROM org.organisation_contacts AS c
          WHERE c.organisation_id = o.organisation_id
            AND c.contact_status = 'ACTIVE'
        )
      )
      ORDER BY o.created_at DESC
    ),
    '[]'::jsonb
  )
  INTO v_result
  FROM org.organisations AS o;

  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.create_organisation_with_roles(
  p_legal_name text,
  p_trading_name text,
  p_organisation_type text,
  p_legal_form text DEFAULT NULL,
  p_registration_number text DEFAULT NULL,
  p_tax_identification_number text DEFAULT NULL,
  p_website_url text DEFAULT NULL,
  p_roles text[] DEFAULT ARRAY[]::text[],
  p_contact_name text DEFAULT NULL,
  p_contact_email text DEFAULT NULL,
  p_contact_phone text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_organisation_id uuid;
  v_organisation_code varchar(40);
  v_role_count integer;
  v_allowed_roles text[] := ARRAY['CUSTOMER', 'SUPPLIER']::text[];
  v_allowed_types text[] := ARRAY[
    'COMPANY', 'SOLE_PROPRIETORSHIP', 'PARTNERSHIP', 'COOPERATIVE',
    'PUBLIC_INSTITUTION', 'NON_PROFIT', 'INDIVIDUAL_BUSINESS', 'OTHER'
  ]::text[];
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.current_user_permissions(NULL::uuid) AS permission
    WHERE permission.permission_code = 'org.organisations.create'
  ) THEN
    RAISE EXCEPTION 'Permission denied: org.organisations.create' USING ERRCODE = '42501';
  END IF;

  IF NULLIF(btrim(p_legal_name), '') IS NULL THEN
    RAISE EXCEPTION 'Legal name is required' USING ERRCODE = '22023';
  END IF;

  IF p_organisation_type IS NULL OR NOT (p_organisation_type = ANY(v_allowed_types)) THEN
    RAISE EXCEPTION 'Invalid organisation type' USING ERRCODE = '22023';
  END IF;

  IF p_roles IS NULL OR cardinality(p_roles) = 0
     OR EXISTS (
       SELECT 1 FROM unnest(p_roles) AS requested(role_code)
       WHERE requested.role_code <> ALL(v_allowed_roles)
     ) THEN
    RAISE EXCEPTION 'Select CUSTOMER, SUPPLIER, or both' USING ERRCODE = '22023';
  END IF;

  IF NULLIF(btrim(p_contact_email), '') IS NOT NULL
     AND NULLIF(btrim(p_contact_email), '') !~* '^[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}$' THEN
    RAISE EXCEPTION 'Contact email address is invalid' USING ERRCODE = '22023';
  END IF;

  v_organisation_code := 'ORG-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12));

  INSERT INTO org.organisations (
    organisation_code,
    legal_name,
    trading_name,
    organisation_type,
    legal_form,
    registration_number,
    tax_identification_number,
    website_url,
    organisation_status,
    onboarding_source,
    created_by,
    updated_by
  )
  VALUES (
    v_organisation_code,
    btrim(p_legal_name),
    NULLIF(btrim(p_trading_name), ''),
    p_organisation_type,
    NULLIF(btrim(p_legal_form), ''),
    NULLIF(btrim(p_registration_number), ''),
    NULLIF(btrim(p_tax_identification_number), ''),
    NULLIF(btrim(p_website_url), ''),
    'PENDING',
    'INTERNAL',
    v_user_id,
    v_user_id
  )
  RETURNING organisation_id INTO v_organisation_id;

  INSERT INTO org.organisation_roles (
    organisation_id, role_code, role_status, effective_from, created_by
  )
  SELECT v_organisation_id, requested.role_code, 'PENDING', CURRENT_DATE, v_user_id
  FROM (
    SELECT DISTINCT unnest(p_roles) AS role_code
  ) AS requested;

  IF NULLIF(btrim(p_contact_name), '') IS NOT NULL THEN
    INSERT INTO org.organisation_contacts (
      organisation_id,
      contact_name,
      email_address,
      phone_number,
      contact_type,
      is_primary,
      is_authorised_contact,
      contact_status,
      created_by,
      updated_by
    )
    VALUES (
      v_organisation_id,
      btrim(p_contact_name),
      NULLIF(btrim(p_contact_email), ''),
      NULLIF(btrim(p_contact_phone), ''),
      'GENERAL',
      TRUE,
      FALSE,
      'ACTIVE',
      v_user_id,
      v_user_id
    );
  END IF;

  SELECT count(*)::integer INTO v_role_count
  FROM org.organisation_roles AS r
  WHERE r.organisation_id = v_organisation_id;

  RETURN jsonb_build_object(
    'organisation_id', v_organisation_id,
    'organisation_code', v_organisation_code,
    'organisation_status', 'PENDING',
    'role_count', v_role_count
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.list_organisations() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.create_organisation_with_roles(
  text, text, text, text, text, text, text, text[], text, text, text
) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.list_organisations() TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_organisation_with_roles(
  text, text, text, text, text, text, text, text[], text, text, text
) TO authenticated;
