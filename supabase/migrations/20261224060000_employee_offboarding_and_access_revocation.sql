CREATE OR REPLACE FUNCTION identity.current_user_permissions(p_organisation_id uuid DEFAULT NULL::uuid)
RETURNS TABLE(permission_code character varying, role_code character varying)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
  SELECT DISTINCT p.permission_code, r.role_code
  FROM identity.user_roles ur
  JOIN identity.roles r ON r.role_id = ur.role_id
  JOIN identity.role_permissions rp ON rp.role_id = r.role_id
  JOIN identity.permissions p ON p.permission_id = rp.permission_id
  JOIN identity.profiles profile ON profile.user_id = ur.user_id
  WHERE ur.user_id = auth.uid()
    AND auth.uid() IS NOT NULL
    AND profile.profile_status = 'ACTIVE'
    AND r.is_active = TRUE AND p.is_active = TRUE
    AND ur.revoked_at IS NULL AND ur.effective_from <= NOW()
    AND (ur.effective_to IS NULL OR ur.effective_to > NOW())
    AND ((r.scope_type = 'SYSTEM' AND ur.organisation_id IS NULL)
      OR (r.scope_type = 'ORGANISATION' AND p_organisation_id IS NOT NULL AND ur.organisation_id = p_organisation_id));
$function$;

CREATE OR REPLACE FUNCTION public.manage_employee_offboarding(p_user_id uuid, p_action text, p_reason text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_before jsonb; v_after jsonb; v_employee_status text; v_event_type text; v_summary text;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
  IF p_user_id IS NULL OR p_user_id = auth.uid() THEN RAISE EXCEPTION 'You cannot offboard your own account' USING ERRCODE='42501'; END IF;
  IF NOT identity.has_permission('hr.employees.update', NULL) OR NOT identity.has_permission('identity.users.suspend', NULL) THEN
    RAISE EXCEPTION 'Employee offboarding permission required' USING ERRCODE='42501';
  END IF;
  IF length(btrim(coalesce(p_reason,''))) < 5 OR length(btrim(p_reason)) > 1000 THEN RAISE EXCEPTION 'Provide an explanation between 5 and 1000 characters'; END IF;
  IF upper(coalesce(p_action,'')) NOT IN ('SUSPEND','TERMINATE','REACTIVATE') THEN RAISE EXCEPTION 'Unsupported employee offboarding action'; END IF;
  SELECT jsonb_build_object('employee',to_jsonb(e),'profile_status',p.profile_status,'staff_access_status',sp.staff_access_status), e.employment_status
  INTO v_before,v_employee_status
  FROM hr.employee_records e JOIN identity.profiles p ON p.user_id=e.user_id
  LEFT JOIN identity.staff_profiles sp ON sp.user_id=e.user_id
  WHERE e.user_id=p_user_id FOR UPDATE OF e,p;
  IF NOT FOUND THEN RAISE EXCEPTION 'Employee record not found'; END IF;

  IF upper(p_action)='SUSPEND' THEN
    IF v_employee_status='EXITED' THEN RAISE EXCEPTION 'Terminated employees cannot be suspended'; END IF;
    UPDATE hr.employee_records SET employment_status='SUSPENDED',updated_by=auth.uid(),updated_at=now() WHERE user_id=p_user_id;
    UPDATE identity.profiles SET profile_status='SUSPENDED',updated_at=now() WHERE user_id=p_user_id;
    UPDATE identity.staff_profiles SET staff_access_status='SUSPENDED',updated_at=now() WHERE user_id=p_user_id;
    v_event_type:='EMPLOYEE_ACCESS_SUSPENDED'; v_summary:='Employee access suspended: '||btrim(p_reason);
  ELSIF upper(p_action)='REACTIVATE' THEN
    IF v_employee_status='EXITED' THEN RAISE EXCEPTION 'Terminated employment cannot be reactivated from this workflow'; END IF;
    UPDATE hr.employee_records SET employment_status='ACTIVE',updated_by=auth.uid(),updated_at=now() WHERE user_id=p_user_id;
    UPDATE identity.profiles SET profile_status='ACTIVE',updated_at=now() WHERE user_id=p_user_id;
    UPDATE identity.staff_profiles SET staff_access_status='ACTIVE',updated_at=now() WHERE user_id=p_user_id;
    v_event_type:='EMPLOYEE_ACCESS_RESTORED'; v_summary:='Employee access restored: '||btrim(p_reason);
  ELSE
    IF v_employee_status='EXITED' THEN RAISE EXCEPTION 'Employment is already terminated'; END IF;
    UPDATE hr.employee_records SET employment_status='EXITED',updated_by=auth.uid(),updated_at=now() WHERE user_id=p_user_id;
    UPDATE identity.profiles SET profile_status='DEACTIVATED',updated_at=now() WHERE user_id=p_user_id;
    UPDATE identity.staff_profiles SET staff_access_status='REVOKED',updated_at=now() WHERE user_id=p_user_id;
    UPDATE identity.user_roles SET revoked_at=now(),revoked_by=auth.uid(),
      assignment_reason=concat_ws(' | ',assignment_reason,'EMPLOYMENT TERMINATED: '||btrim(p_reason))
      WHERE user_id=p_user_id AND revoked_at IS NULL;
    v_event_type:='EMPLOYMENT_TERMINATED'; v_summary:='Employment terminated and access revoked: '||btrim(p_reason);
  END IF;
  DELETE FROM auth.sessions WHERE user_id=p_user_id;
  SELECT jsonb_build_object('employee',to_jsonb(e),'profile_status',p.profile_status,'staff_access_status',sp.staff_access_status)
  INTO v_after FROM hr.employee_records e JOIN identity.profiles p ON p.user_id=e.user_id
  LEFT JOIN identity.staff_profiles sp ON sp.user_id=e.user_id WHERE e.user_id=p_user_id;
  INSERT INTO hr.employee_events(user_id,event_type,event_summary,before_state,after_state,actor_user_id)
  VALUES(p_user_id,v_event_type,v_summary,v_before,v_after,auth.uid());
END;
$function$;

REVOKE ALL ON FUNCTION public.manage_employee_offboarding(uuid,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.manage_employee_offboarding(uuid,text,text) TO authenticated;
