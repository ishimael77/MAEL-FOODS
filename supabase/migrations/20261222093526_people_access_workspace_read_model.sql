-- Permission-scoped staff profiles, role assignments and role permission catalogue.
BEGIN;
INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id FROM identity.roles r CROSS JOIN identity.permissions p
WHERE r.role_code IN ('PLATFORM_ADMIN','MANAGING_DIRECTOR','HR_MANAGER','INTERNAL_AUDITOR')
AND p.permission_code IN ('identity.users.read','identity.roles.read')
ON CONFLICT DO NOTHING;
CREATE OR REPLACE FUNCTION public.list_people_workspace()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_result jsonb;v_users boolean;v_roles boolean;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 v_users:=EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='identity.users.read');
 v_roles:=EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='identity.roles.read');
 IF NOT v_users AND NOT v_roles THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 SELECT jsonb_build_object(
 'users',CASE WHEN v_users THEN COALESCE((SELECT jsonb_agg(jsonb_build_object('user_id',p.user_id,'display_name',p.display_name,'phone_number',p.phone_number,'preferred_language',p.preferred_language,'profile_status',p.profile_status,'last_seen_at',p.last_seen_at,'created_at',p.created_at,'role_assignments',(SELECT COALESCE(jsonb_agg(jsonb_build_object('user_role_id',ur.user_role_id,'role_code',r.role_code,'role_name',r.role_name,'organisation_id',ur.organisation_id,'effective_from',ur.effective_from,'effective_to',ur.effective_to,'revoked_at',ur.revoked_at,'assignment_reason',ur.assignment_reason) ORDER BY r.role_name),'[]'::jsonb) FROM identity.user_roles ur JOIN identity.roles r ON r.role_id=ur.role_id WHERE ur.user_id=p.user_id)) ORDER BY p.display_name) FROM identity.profiles p),'[]'::jsonb) ELSE '[]'::jsonb END,
 'roles',CASE WHEN v_roles THEN COALESCE((SELECT jsonb_agg(jsonb_build_object('role_id',r.role_id,'role_code',r.role_code,'role_name',r.role_name,'role_description',r.role_description,'scope_type',r.scope_type,'is_system_role',r.is_system_role,'is_active',r.is_active,'permission_codes',(SELECT COALESCE(jsonb_agg(pm.permission_code ORDER BY pm.permission_code),'[]'::jsonb) FROM identity.role_permissions rp JOIN identity.permissions pm ON pm.permission_id=rp.permission_id WHERE rp.role_id=r.role_id AND pm.is_active)) ORDER BY r.role_name) FROM identity.roles r),'[]'::jsonb) ELSE '[]'::jsonb END
 ) INTO v_result;
 RETURN v_result;
END;
$function$;
REVOKE ALL ON FUNCTION public.list_people_workspace() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.list_people_workspace() TO authenticated;
COMMIT;