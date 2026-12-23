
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
DECLARE v_org uuid; v_creator uuid; v_previous text; v_new text;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
 IF NOT EXISTS (SELECT 1 FROM identity.current_user_permissions(NULL::uuid) p WHERE p.permission_code='org.roles.approve')
 THEN RAISE EXCEPTION 'Permission denied'; END IF;
 IF p_decision NOT IN ('APPROVED','REJECTED') THEN RAISE EXCEPTION 'Decision must be APPROVED or REJECTED'; END IF;
 IF NULLIF(btrim(p_reason),'') IS NULL THEN RAISE EXCEPTION 'A decision reason is required'; END IF;
 SELECT organisation_id,created_by,role_status INTO v_org,v_creator,v_previous
 FROM org.organisation_roles WHERE organisation_role_id=p_organisation_role_id AND role_status='PENDING' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Pending organisation role not found'; END IF;
 IF v_creator IS NULL OR v_creator=auth.uid() THEN RAISE EXCEPTION 'Maker-checker control: requester cannot approve their own role'; END IF;
 v_new := CASE WHEN p_decision='APPROVED' THEN 'ACTIVE' ELSE 'REJECTED' END;
 UPDATE org.organisation_roles
 SET role_status=v_new,approved_at=now(),approved_by=auth.uid()
 WHERE organisation_role_id=p_organisation_role_id;
 INSERT INTO org.organisation_role_events
 (organisation_role_id,organisation_id,action_code,previous_status,new_status,reason,actor_user_id)
 VALUES
 (p_organisation_role_id,v_org,p_decision,v_previous,v_new,btrim(p_reason),auth.uid());

 UPDATE org.organisations o
 SET organisation_status = CASE
   WHEN EXISTS (SELECT 1 FROM org.organisation_roles r WHERE r.organisation_id=v_org AND r.role_status='ACTIVE') THEN 'ACTIVE'
   WHEN NOT EXISTS (SELECT 1 FROM org.organisation_roles r WHERE r.organisation_id=v_org AND r.role_status='PENDING') THEN 'REJECTED'
   ELSE 'PENDING'
 END,
 updated_at=now(),updated_by=auth.uid()
 WHERE o.organisation_id=v_org;
END;
$function$;
REVOKE ALL ON FUNCTION public.review_organisation_role(uuid,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.review_organisation_role(uuid,text,text) TO authenticated;
