-- Permission-scoped register of private organisation verification documents.
BEGIN;
INSERT INTO identity.permissions(permission_code,permission_name,domain_code,resource_code,action_code,permission_description,is_sensitive)
VALUES ('org.verifications.read','View organisation verification documents','ORGANISATION','VERIFICATIONS','READ','View organisation verification metadata and retrieve short-lived signed document links.',true)
ON CONFLICT(permission_code) DO UPDATE SET permission_name=EXCLUDED.permission_name,permission_description=EXCLUDED.permission_description,is_active=true;
INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id FROM identity.roles r CROSS JOIN identity.permissions p
WHERE r.role_code IN ('PLATFORM_ADMIN','MANAGING_DIRECTOR','INTERNAL_AUDITOR','FINANCE_MANAGER')
AND p.permission_code='org.verifications.read'
ON CONFLICT DO NOTHING;
CREATE OR REPLACE FUNCTION public.list_organisation_documents()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_result jsonb;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='org.verifications.read') THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 SELECT jsonb_build_object(
 'documents',COALESCE((SELECT jsonb_agg(jsonb_build_object('organisation_verification_id',v.organisation_verification_id,'organisation_id',v.organisation_id,'organisation_name',COALESCE(o.trading_name,o.legal_name),'verification_type',v.verification_type,'verification_status',v.verification_status,'verification_reference',v.verification_reference,'document_path',v.document_path,'document_name',v.document_name,'document_mime_type',v.document_mime_type,'document_size_bytes',v.document_size_bytes,'submitted_at',v.submitted_at,'reviewed_at',v.reviewed_at,'valid_from',v.valid_from,'valid_until',v.valid_until,'reviewer_notes',v.reviewer_notes,'created_at',v.created_at) ORDER BY v.created_at DESC) FROM org.organisation_verifications v JOIN org.organisations o ON o.organisation_id=v.organisation_id),'[]'::jsonb),
 'organisations',COALESCE((SELECT jsonb_agg(jsonb_build_object('organisation_id',o.organisation_id,'legal_name',o.legal_name,'trading_name',o.trading_name) ORDER BY o.legal_name) FROM org.organisations o),'[]'::jsonb)
 ) INTO v_result;
 RETURN v_result;
END;
$function$;
REVOKE ALL ON FUNCTION public.list_organisation_documents() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.list_organisation_documents() TO authenticated;
COMMIT;