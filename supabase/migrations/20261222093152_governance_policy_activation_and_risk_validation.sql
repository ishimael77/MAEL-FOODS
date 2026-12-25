-- Tighten policy version activation dates and risk owner role validation.
CREATE OR REPLACE FUNCTION public.activate_doa_policy(p_policy_version_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_policy governance.doa_policy_versions%ROWTYPE;v_active governance.doa_policy_versions%ROWTYPE;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='governance.policies.approve') THEN RAISE EXCEPTION 'Board approval permission required'; END IF;
 SELECT * INTO v_policy FROM governance.doa_policy_versions WHERE policy_version_id=p_policy_version_id FOR UPDATE;
 IF NOT FOUND OR v_policy.policy_status<>'APPROVED' OR v_policy.approved_by=auth.uid() THEN RAISE EXCEPTION 'Only Board-approved policy versions not approved by this actor may be activated'; END IF;
 IF v_policy.effective_from>CURRENT_DATE THEN RAISE EXCEPTION 'Policy effective date is in the future'; END IF;
 IF NOT EXISTS(SELECT 1 FROM governance.doa_approval_thresholds WHERE policy_version_id=p_policy_version_id AND is_active) THEN RAISE EXCEPTION 'Active thresholds are required'; END IF;
 SELECT * INTO v_active FROM governance.doa_policy_versions WHERE policy_code=v_policy.policy_code AND policy_status='ACTIVE' AND policy_version_id<>p_policy_version_id FOR UPDATE;
 IF FOUND THEN
  IF v_policy.effective_from<=v_active.effective_from THEN RAISE EXCEPTION 'New policy effective date must follow the currently active version'; END IF;
  UPDATE governance.doa_policy_versions SET policy_status='RETIRED',effective_to=v_policy.effective_from-1 WHERE policy_version_id=v_active.policy_version_id;
 END IF;
 UPDATE governance.doa_policy_versions SET policy_status='ACTIVE',effective_to=NULL WHERE policy_version_id=p_policy_version_id;
END;
$function$;
CREATE OR REPLACE FUNCTION public.create_enterprise_risk(p_risk_code text,p_risk_title text,p_risk_description text,p_risk_category text,p_owner_role_code text,p_inherent_likelihood smallint,p_inherent_impact smallint,p_existing_controls text,p_residual_likelihood smallint,p_residual_impact smallint,p_mitigation_plan text,p_review_due_date date)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_id uuid;v_role uuid;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='governance.risks.manage') THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 IF nullif(btrim(p_risk_code),'') IS NULL OR nullif(btrim(p_risk_title),'') IS NULL OR nullif(btrim(p_risk_description),'') IS NULL OR nullif(btrim(p_risk_category),'') IS NULL THEN RAISE EXCEPTION 'Risk code, title, description and category are required'; END IF;
 IF p_inherent_likelihood NOT BETWEEN 1 AND 5 OR p_inherent_impact NOT BETWEEN 1 AND 5 OR p_residual_likelihood NOT BETWEEN 1 AND 5 OR p_residual_impact NOT BETWEEN 1 AND 5 THEN RAISE EXCEPTION 'Likelihood and impact must be between 1 and 5'; END IF;
 IF p_owner_role_code IS NOT NULL THEN SELECT role_id INTO v_role FROM identity.roles WHERE role_code=upper(btrim(p_owner_role_code)) AND is_active; IF v_role IS NULL THEN RAISE EXCEPTION 'Risk owner role is not active'; END IF; END IF;
 INSERT INTO governance.risk_register(risk_code,risk_title,risk_description,risk_category,owner_role_id,inherent_likelihood,inherent_impact,existing_controls,residual_likelihood,residual_impact,mitigation_plan,review_due_date,created_by)
 VALUES(upper(btrim(p_risk_code)),btrim(p_risk_title),btrim(p_risk_description),upper(btrim(p_risk_category)),v_role,p_inherent_likelihood,p_inherent_impact,p_existing_controls,p_residual_likelihood,p_residual_impact,p_mitigation_plan,p_review_due_date,auth.uid())
 RETURNING risk_id INTO v_id;RETURN v_id;
END;
$function$;
REVOKE ALL ON FUNCTION public.activate_doa_policy(uuid) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.create_enterprise_risk(text,text,text,text,text,smallint,smallint,text,smallint,smallint,text,date) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.activate_doa_policy(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_enterprise_risk(text,text,text,text,text,smallint,smallint,text,smallint,smallint,text,date) TO authenticated;