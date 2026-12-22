-- MAEL FOODS EMS
-- Migration 0045: Authenticated, organisation-scoped permission evaluation.
-- No direct table grants or role assignments are introduced.

BEGIN;

CREATE OR REPLACE FUNCTION identity.current_user_permissions(
  p_organisation_id UUID DEFAULT NULL
)
RETURNS TABLE (
  permission_code VARCHAR(120),
  role_code VARCHAR(80)
)
LANGUAGE SQL
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT DISTINCT p.permission_code, r.role_code
  FROM identity.user_roles AS ur
  JOIN identity.roles AS r
    ON r.role_id = ur.role_id
  JOIN identity.role_permissions AS rp
    ON rp.role_id = r.role_id
  JOIN identity.permissions AS p
    ON p.permission_id = rp.permission_id
  WHERE ur.user_id = auth.uid()
    AND auth.uid() IS NOT NULL
    AND r.is_active = TRUE
    AND p.is_active = TRUE
    AND ur.revoked_at IS NULL
    AND ur.effective_from <= NOW()
    AND (ur.effective_to IS NULL OR ur.effective_to > NOW())
    AND (
      (r.scope_type = 'SYSTEM' AND ur.organisation_id IS NULL)
      OR
      (
        r.scope_type = 'ORGANISATION'
        AND p_organisation_id IS NOT NULL
        AND ur.organisation_id = p_organisation_id
      )
    );
$function$;

CREATE OR REPLACE FUNCTION identity.has_permission(
  p_permission_code VARCHAR(120),
  p_organisation_id UUID DEFAULT NULL
)
RETURNS BOOLEAN
LANGUAGE SQL
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM identity.current_user_permissions(p_organisation_id) AS up
    WHERE up.permission_code = p_permission_code
  );
$function$;

-- Public RPC wrappers expose only the authenticated caller's effective grants.
CREATE OR REPLACE FUNCTION public.current_user_permissions(
  p_organisation_id UUID DEFAULT NULL
)
RETURNS TABLE (
  permission_code VARCHAR(120),
  role_code VARCHAR(80)
)
LANGUAGE SQL
STABLE
SECURITY INVOKER
SET search_path = ''
AS $function$
  SELECT up.permission_code, up.role_code
  FROM identity.current_user_permissions(p_organisation_id) AS up;
$function$;

CREATE OR REPLACE FUNCTION public.has_permission(
  p_permission_code VARCHAR(120),
  p_organisation_id UUID DEFAULT NULL
)
RETURNS BOOLEAN
LANGUAGE SQL
STABLE
SECURITY INVOKER
SET search_path = ''
AS $function$
  SELECT identity.has_permission(p_permission_code, p_organisation_id);
$function$;

REVOKE ALL ON FUNCTION identity.current_user_permissions(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION identity.has_permission(VARCHAR, UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.current_user_permissions(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.has_permission(VARCHAR, UUID) FROM PUBLIC, anon;

GRANT USAGE ON SCHEMA identity TO authenticated;
GRANT EXECUTE ON FUNCTION identity.current_user_permissions(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION identity.has_permission(VARCHAR, UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.current_user_permissions(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.has_permission(VARCHAR, UUID) TO authenticated;

COMMENT ON FUNCTION identity.current_user_permissions(UUID) IS
'Returns only the authenticated user effective permissions for the requested organisation and active assignment period.';
COMMENT ON FUNCTION identity.has_permission(VARCHAR, UUID) IS
'Checks an authenticated user permission without exposing role assignment tables.';
COMMENT ON FUNCTION public.current_user_permissions(UUID) IS
'Authenticated RPC wrapper returning the caller effective permission codes and role codes.';
COMMENT ON FUNCTION public.has_permission(VARCHAR, UUID) IS
'Authenticated RPC wrapper for a single permission check.';

COMMIT;
