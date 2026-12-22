
INSERT INTO identity.permissions
(permission_code, permission_name, domain_code, resource_code, action_code, permission_description, is_sensitive, is_active)
VALUES
('org.verifications.manage','Submit organisation verification documents','ORG','VERIFICATIONS','MANAGE','Submit organisation verification metadata and supporting documents.',true,true),
('org.verifications.review','Review organisation verification records','ORG','VERIFICATIONS','REVIEW','Approve or reject submitted organisation verification records.',true,true),
('org.roles.approve','Approve or reject organisation business roles','ORG','ORGANISATION_ROLES','APPROVE','Approve or reject pending supplier and customer role onboarding.',true,true)
ON CONFLICT (permission_code) DO UPDATE SET
 permission_name=EXCLUDED.permission_name,
 permission_description=EXCLUDED.permission_description,
 is_active=true;

INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON p.permission_code IN
 ('org.verifications.manage','org.verifications.review','org.roles.approve')
WHERE r.role_code='PLATFORM_ADMIN'
ON CONFLICT DO NOTHING;

ALTER TABLE org.organisation_verifications
 ADD COLUMN IF NOT EXISTS document_path text,
 ADD COLUMN IF NOT EXISTS document_name text,
 ADD COLUMN IF NOT EXISTS document_mime_type text,
 ADD COLUMN IF NOT EXISTS document_size_bytes bigint;

ALTER TABLE org.organisation_verifications
 ADD CONSTRAINT organisation_verifications_document_size_ck
 CHECK (document_size_bytes IS NULL OR (document_size_bytes > 0 AND document_size_bytes <= 10485760));

CREATE TABLE IF NOT EXISTS org.organisation_role_events (
 organisation_role_event_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 organisation_role_id uuid NOT NULL REFERENCES org.organisation_roles(organisation_role_id),
 organisation_id uuid NOT NULL REFERENCES org.organisations(organisation_id),
 action_code varchar(24) NOT NULL CHECK (action_code IN ('APPROVED','REJECTED','SUSPENDED','REACTIVATED')),
 previous_status varchar(24) NOT NULL,
 new_status varchar(24) NOT NULL,
 reason text NOT NULL CHECK (btrim(reason) <> ''),
 actor_user_id uuid NOT NULL REFERENCES identity.profiles(user_id),
 created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE org.organisation_role_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE org.organisation_role_events FORCE ROW LEVEL SECURITY;
REVOKE ALL ON org.organisation_role_events FROM PUBLIC, anon, authenticated;

INSERT INTO storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
VALUES ('organisation-verification-documents','organisation-verification-documents',false,10485760,
 ARRAY['application/pdf','image/jpeg','image/png'])
ON CONFLICT (id) DO UPDATE SET public=false,file_size_limit=10485760,
 allowed_mime_types=EXCLUDED.allowed_mime_types;

DROP POLICY IF EXISTS "Org verification upload" ON storage.objects;
CREATE POLICY "Org verification upload" ON storage.objects
 FOR INSERT TO authenticated
 WITH CHECK (
  bucket_id='organisation-verification-documents'
  AND (storage.foldername(name))[1] IS NOT NULL
  AND EXISTS (SELECT 1 FROM identity.current_user_permissions(NULL::uuid) p WHERE p.permission_code='org.verifications.manage')
  AND EXISTS (SELECT 1 FROM org.organisations o WHERE o.organisation_id::text=(storage.foldername(name))[1])
 );
DROP POLICY IF EXISTS "Org verification read" ON storage.objects;
CREATE POLICY "Org verification read" ON storage.objects
 FOR SELECT TO authenticated
 USING (
  bucket_id='organisation-verification-documents'
  AND EXISTS (SELECT 1 FROM identity.current_user_permissions(NULL::uuid) p WHERE p.permission_code IN ('org.organisations.detail.read','org.verifications.review'))
  AND EXISTS (SELECT 1 FROM org.organisations o WHERE o.organisation_id::text=(storage.foldername(name))[1])
 );
DROP POLICY IF EXISTS "Org verification delete" ON storage.objects;
CREATE POLICY "Org verification delete" ON storage.objects
 FOR DELETE TO authenticated
 USING (
  bucket_id='organisation-verification-documents'
  AND EXISTS (SELECT 1 FROM identity.current_user_permissions(NULL::uuid) p WHERE p.permission_code='org.verifications.review')
 );

CREATE OR REPLACE FUNCTION public.submit_organisation_verification(
 p_organisation_id uuid,
 p_verification_type text,
 p_verification_reference text,
 p_document_path text,
 p_document_name text,
 p_document_mime_type text,
 p_document_size_bytes bigint
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE v_id uuid;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
 IF NOT EXISTS (SELECT 1 FROM identity.current_user_permissions(NULL::uuid) p WHERE p.permission_code='org.verifications.manage')
 THEN RAISE EXCEPTION 'Permission denied'; END IF;
 IF p_verification_type NOT IN ('BUSINESS_REGISTRATION','TAX_IDENTIFICATION','BUSINESS_LICENCE','BANK_ACCOUNT','IDENTITY','ADDRESS','FOOD_SAFETY','OTHER')
 THEN RAISE EXCEPTION 'Unsupported verification type'; END IF;
 IF p_document_mime_type NOT IN ('application/pdf','image/jpeg','image/png')
 OR p_document_size_bytes IS NULL OR p_document_size_bytes < 1 OR p_document_size_bytes > 10485760
 THEN RAISE EXCEPTION 'Document must be PDF, JPEG or PNG and no larger than 10 MB'; END IF;
 IF p_document_path IS NULL OR (storage.foldername(p_document_path))[1] <> p_organisation_id::text
 THEN RAISE EXCEPTION 'Invalid document storage path'; END IF;
 IF NOT EXISTS (SELECT 1 FROM storage.objects so
   WHERE so.bucket_id='organisation-verification-documents' AND so.name=p_document_path)
 THEN RAISE EXCEPTION 'Uploaded document was not found in the private verification bucket'; END IF;
 IF NOT EXISTS (SELECT 1 FROM org.organisations o WHERE o.organisation_id=p_organisation_id)
 THEN RAISE EXCEPTION 'Organisation not found'; END IF;
 INSERT INTO org.organisation_verifications
 (organisation_id,verification_type,verification_status,submitted_at,verification_reference,
  document_path,document_name,document_mime_type,document_size_bytes,created_by)
 VALUES
 (p_organisation_id,p_verification_type,'PENDING',now(),NULLIF(btrim(p_verification_reference),''),
  p_document_path,NULLIF(btrim(p_document_name),''),p_document_mime_type,p_document_size_bytes,auth.uid())
 RETURNING organisation_verification_id INTO v_id;
 RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.review_organisation_verification(
 p_verification_id uuid,
 p_decision text,
 p_reviewer_notes text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE v_creator uuid;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
 IF NOT EXISTS (SELECT 1 FROM identity.current_user_permissions(NULL::uuid) p WHERE p.permission_code='org.verifications.review')
 THEN RAISE EXCEPTION 'Permission denied'; END IF;
 IF p_decision NOT IN ('VERIFIED','REJECTED') THEN RAISE EXCEPTION 'Decision must be VERIFIED or REJECTED'; END IF;
 SELECT created_by INTO v_creator FROM org.organisation_verifications
 WHERE organisation_verification_id=p_verification_id AND verification_status IN ('PENDING','IN_REVIEW')
 FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Pending verification record not found'; END IF;
 IF v_creator=auth.uid() THEN RAISE EXCEPTION 'Maker-checker control: submitter cannot review their own verification'; END IF;
 UPDATE org.organisation_verifications
 SET verification_status=p_decision,reviewed_at=now(),reviewed_by=auth.uid(),
     reviewer_notes=NULLIF(btrim(p_reviewer_notes),'')
 WHERE organisation_verification_id=p_verification_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.review_organisation_role(
 p_organisation_role_id uuid,
 p_decision text,
 p_reason text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE v_org uuid; v_creator uuid; v_previous text;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
 IF NOT EXISTS (SELECT 1 FROM identity.current_user_permissions(NULL::uuid) p WHERE p.permission_code='org.roles.approve')
 THEN RAISE EXCEPTION 'Permission denied'; END IF;
 IF p_decision NOT IN ('APPROVED','REJECTED') THEN RAISE EXCEPTION 'Decision must be APPROVED or REJECTED'; END IF;
 IF NULLIF(btrim(p_reason),'') IS NULL THEN RAISE EXCEPTION 'A decision reason is required'; END IF;
 SELECT organisation_id,created_by,role_status INTO v_org,v_creator,v_previous
 FROM org.organisation_roles WHERE organisation_role_id=p_organisation_role_id AND role_status='PENDING' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Pending organisation role not found'; END IF;
 IF v_creator=auth.uid() THEN RAISE EXCEPTION 'Maker-checker control: requester cannot approve their own role'; END IF;
 UPDATE org.organisation_roles
 SET role_status=CASE WHEN p_decision='APPROVED' THEN 'ACTIVE' ELSE 'REJECTED' END,
     approved_at=now(),approved_by=auth.uid()
 WHERE organisation_role_id=p_organisation_role_id;
 INSERT INTO org.organisation_role_events
 (organisation_role_id,organisation_id,action_code,previous_status,new_status,reason,actor_user_id)
 VALUES
 (p_organisation_role_id,v_org,p_decision,v_previous,
  CASE WHEN p_decision='APPROVED' THEN 'ACTIVE' ELSE 'REJECTED' END,btrim(p_reason),auth.uid());
END;
$function$;

REVOKE ALL ON FUNCTION public.submit_organisation_verification(uuid,text,text,text,text,text,bigint) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.review_organisation_verification(uuid,text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.review_organisation_role(uuid,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.submit_organisation_verification(uuid,text,text,text,text,text,bigint) TO authenticated;
GRANT EXECUTE ON FUNCTION public.review_organisation_verification(uuid,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.review_organisation_role(uuid,text,text) TO authenticated;
