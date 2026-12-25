
INSERT INTO identity.permissions
(permission_code, permission_name, domain_code, resource_code, action_code, permission_description, is_sensitive, is_active)
VALUES
('org.organisations.detail.read','Read organisation details','ORG','ORGANISATIONS','READ_DETAIL','Read contacts, addresses, verification and agreement records.',false,true),
('org.contacts.manage','Manage organisation contacts','ORG','CONTACTS','MANAGE','Create and update organisation contact records.',false,true),
('org.addresses.manage','Manage organisation addresses','ORG','ADDRESSES','MANAGE','Create and update organisation address records.',false,true)
ON CONFLICT (permission_code) DO UPDATE SET
 permission_name=EXCLUDED.permission_name,
 permission_description=EXCLUDED.permission_description,
 is_active=true;

INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON p.permission_code IN
 ('org.organisations.detail.read','org.contacts.manage','org.addresses.manage')
WHERE r.role_code='PLATFORM_ADMIN'
ON CONFLICT DO NOTHING;

CREATE OR REPLACE FUNCTION public.get_organisation_detail(p_organisation_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE v_result jsonb;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
 IF NOT EXISTS (
   SELECT 1 FROM identity.current_user_permissions(NULL::uuid) p
   WHERE p.permission_code IN ('org.organisations.read','org.organisations.detail.read')
   GROUP BY p.permission_code
   HAVING count(*) > 0
 ) OR NOT EXISTS (
   SELECT 1 FROM identity.current_user_permissions(NULL::uuid) p
   WHERE p.permission_code='org.organisations.read'
 ) THEN RAISE EXCEPTION 'Permission denied'; END IF;

 SELECT jsonb_build_object(
   'organisation',to_jsonb(o),
   'roles',COALESCE((SELECT jsonb_agg(to_jsonb(r) ORDER BY r.role_code,r.effective_from DESC)
      FROM org.organisation_roles r WHERE r.organisation_id=o.organisation_id),'[]'::jsonb),
   'contacts',COALESCE((SELECT jsonb_agg(to_jsonb(c) ORDER BY c.is_primary DESC,c.contact_name)
      FROM org.organisation_contacts c WHERE c.organisation_id=o.organisation_id),'[]'::jsonb),
   'addresses',COALESCE((SELECT jsonb_agg(to_jsonb(a) ORDER BY a.is_primary DESC,a.address_type)
      FROM org.organisation_addresses a WHERE a.organisation_id=o.organisation_id),'[]'::jsonb),
   'verifications',COALESCE((SELECT jsonb_agg(to_jsonb(v) ORDER BY v.created_at DESC)
      FROM org.organisation_verifications v WHERE v.organisation_id=o.organisation_id),'[]'::jsonb),
   'agreements',COALESCE((SELECT jsonb_agg(to_jsonb(g) ORDER BY g.created_at DESC)
      FROM org.organisation_agreements g WHERE g.organisation_id=o.organisation_id),'[]'::jsonb)
 ) INTO v_result
 FROM org.organisations o WHERE o.organisation_id=p_organisation_id;

 IF v_result IS NULL THEN RAISE EXCEPTION 'Organisation not found'; END IF;
 RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.list_active_countries()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
 IF NOT EXISTS (SELECT 1 FROM identity.current_user_permissions(NULL::uuid) p WHERE p.permission_code='org.addresses.manage')
 THEN RAISE EXCEPTION 'Permission denied'; END IF;
 RETURN COALESCE((SELECT jsonb_agg(jsonb_build_object(
   'country_id',c.country_id,'country_code_alpha2',c.country_code_alpha2,'country_name',c.country_name
 ) ORDER BY c.country_name) FROM core.countries c WHERE c.is_active=true),'[]'::jsonb);
END;
$function$;

CREATE OR REPLACE FUNCTION public.add_organisation_contact(
 p_organisation_id uuid,
 p_contact_name text,
 p_job_title text DEFAULT NULL,
 p_department_name text DEFAULT NULL,
 p_email_address text DEFAULT NULL,
 p_phone_number text DEFAULT NULL,
 p_alternative_phone text DEFAULT NULL,
 p_contact_type text DEFAULT 'GENERAL',
 p_is_primary boolean DEFAULT false,
 p_is_authorised_contact boolean DEFAULT false
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE v_id uuid;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
 IF NOT EXISTS (SELECT 1 FROM identity.current_user_permissions(NULL::uuid) p WHERE p.permission_code='org.contacts.manage')
 THEN RAISE EXCEPTION 'Permission denied'; END IF;
 IF NULLIF(btrim(p_contact_name),'') IS NULL THEN RAISE EXCEPTION 'Contact name is required'; END IF;
 IF NOT EXISTS (SELECT 1 FROM org.organisations o WHERE o.organisation_id=p_organisation_id)
 THEN RAISE EXCEPTION 'Organisation not found'; END IF;
 IF p_is_primary THEN
   UPDATE org.organisation_contacts SET is_primary=false,updated_at=now(),updated_by=auth.uid()
   WHERE organisation_id=p_organisation_id AND is_primary=true AND contact_status='ACTIVE';
 END IF;
 INSERT INTO org.organisation_contacts
 (organisation_id,contact_name,job_title,department_name,email_address,phone_number,alternative_phone,
  contact_type,is_primary,is_authorised_contact,created_by,updated_by)
 VALUES
 (p_organisation_id,btrim(p_contact_name),NULLIF(btrim(p_job_title),''),NULLIF(btrim(p_department_name),''),
  NULLIF(lower(btrim(p_email_address)),''),NULLIF(btrim(p_phone_number),''),NULLIF(btrim(p_alternative_phone),''),
  COALESCE(NULLIF(p_contact_type,''),'GENERAL'),COALESCE(p_is_primary,false),
  COALESCE(p_is_authorised_contact,false),auth.uid(),auth.uid())
 RETURNING organisation_contact_id INTO v_id;
 RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.add_organisation_address(
 p_organisation_id uuid,
 p_address_type text,
 p_country_id uuid,
 p_street_address text DEFAULT NULL,
 p_building_name text DEFAULT NULL,
 p_ward text DEFAULT NULL,
 p_region_id uuid DEFAULT NULL,
 p_district_id uuid DEFAULT NULL,
 p_postal_code text DEFAULT NULL,
 p_po_box text DEFAULT NULL,
 p_is_primary boolean DEFAULT false,
 p_address_label text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE v_id uuid;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
 IF NOT EXISTS (SELECT 1 FROM identity.current_user_permissions(NULL::uuid) p WHERE p.permission_code='org.addresses.manage')
 THEN RAISE EXCEPTION 'Permission denied'; END IF;
 IF NOT EXISTS (SELECT 1 FROM org.organisations o WHERE o.organisation_id=p_organisation_id)
 THEN RAISE EXCEPTION 'Organisation not found'; END IF;
 IF NOT EXISTS (SELECT 1 FROM core.countries c WHERE c.country_id=p_country_id AND c.is_active=true)
 THEN RAISE EXCEPTION 'Select a valid active country'; END IF;
 IF p_is_primary THEN
   UPDATE org.organisation_addresses SET is_primary=false,updated_at=now(),updated_by=auth.uid()
   WHERE organisation_id=p_organisation_id AND is_primary=true AND is_active=true;
 END IF;
 INSERT INTO org.organisation_addresses
 (organisation_id,address_type,address_label,country_id,region_id,district_id,street_address,
  building_name,ward,postal_code,po_box,is_primary,created_by,updated_by)
 VALUES
 (p_organisation_id,p_address_type,NULLIF(btrim(p_address_label),''),p_country_id,p_region_id,p_district_id,
  NULLIF(btrim(p_street_address),''),NULLIF(btrim(p_building_name),''),NULLIF(btrim(p_ward),''),
  NULLIF(btrim(p_postal_code),''),NULLIF(btrim(p_po_box),''),COALESCE(p_is_primary,false),auth.uid(),auth.uid())
 RETURNING organisation_address_id INTO v_id;
 RETURN v_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.get_organisation_detail(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.list_active_countries() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.add_organisation_contact(uuid,text,text,text,text,text,text,text,boolean,boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.add_organisation_address(uuid,text,uuid,text,text,text,uuid,uuid,text,text,boolean,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_organisation_detail(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.list_active_countries() TO authenticated;
GRANT EXECUTE ON FUNCTION public.add_organisation_contact(uuid,text,text,text,text,text,text,text,boolean,boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.add_organisation_address(uuid,text,uuid,text,text,text,uuid,uuid,text,text,boolean,text) TO authenticated;
