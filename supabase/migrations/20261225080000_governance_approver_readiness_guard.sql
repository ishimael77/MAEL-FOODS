-- Governance hardening: prevent activation of policies whose approval roles
-- do not have enough active, correctly scoped approvers.
-- This migration intentionally creates no policy, threshold, role assignment,
-- approval request, or risk record.

CREATE OR REPLACE FUNCTION public.activate_doa_policy(p_policy_version_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_policy governance.doa_policy_versions%ROWTYPE;
  v_active governance.doa_policy_versions%ROWTYPE;
  v_organisation_id uuid;
  v_missing record;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.current_user_permissions(NULL::uuid) p
    WHERE p.permission_code='governance.policies.approve'
  ) THEN
    RAISE EXCEPTION 'Board approval permission required' USING ERRCODE='42501';
  END IF;

  SELECT * INTO v_policy
  FROM governance.doa_policy_versions
  WHERE policy_version_id=p_policy_version_id
  FOR UPDATE;

  IF NOT FOUND OR v_policy.policy_status<>'APPROVED'
     OR v_policy.approved_by=auth.uid() THEN
    RAISE EXCEPTION 'Only Board-approved policy versions not approved by this actor may be activated';
  END IF;

  IF v_policy.effective_from>CURRENT_DATE THEN
    RAISE EXCEPTION 'Policy effective date is in the future';
  END IF;

  SELECT organisation_id INTO v_organisation_id
  FROM org.organisations
  WHERE organisation_code='MAEL-HQ'
  LIMIT 1;

  IF v_organisation_id IS NULL THEN
    RAISE EXCEPTION 'MAEL-HQ organisation record is missing';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM governance.doa_approval_thresholds
    WHERE policy_version_id=p_policy_version_id AND is_active
  ) THEN
    RAISE EXCEPTION 'Active thresholds are required';
  END IF;

  -- Each threshold must have enough distinct, active, correctly scoped users
  -- to satisfy its required approval count before the policy can go live.
  SELECT
    t.transaction_type,
    t.currency_code,
    t.step_number,
    t.required_approvals,
    r.role_code,
    count(DISTINCT ur.user_id) FILTER (
      WHERE p.user_id IS NOT NULL
        AND (r.scope_type<>'ORGANISATION' OR m.user_id IS NOT NULL)
    )::integer AS active_approvers
  INTO v_missing
  FROM governance.doa_approval_thresholds t
  JOIN identity.roles r ON r.role_id=t.approver_role_id AND r.is_active
  LEFT JOIN identity.user_roles ur
    ON ur.role_id=t.approver_role_id
   AND ur.revoked_at IS NULL
   AND ur.effective_from<=now()
   AND (ur.effective_to IS NULL OR ur.effective_to>=now())
   AND (
     (r.scope_type='SYSTEM' AND ur.organisation_id IS NULL)
     OR
     (r.scope_type='ORGANISATION' AND ur.organisation_id=v_organisation_id)
   )
  LEFT JOIN identity.profiles p
    ON p.user_id=ur.user_id AND p.profile_status='ACTIVE'
  LEFT JOIN org.organisation_memberships m
    ON m.user_id=ur.user_id
   AND m.organisation_id=v_organisation_id
   AND m.membership_status='ACTIVE'
  WHERE t.policy_version_id=p_policy_version_id AND t.is_active
  GROUP BY t.transaction_type,t.currency_code,t.step_number,t.required_approvals,r.role_code
  HAVING count(DISTINCT ur.user_id) FILTER (
    WHERE p.user_id IS NOT NULL
      AND (r.scope_type<>'ORGANISATION' OR m.user_id IS NOT NULL)
  ) < t.required_approvals
  ORDER BY t.transaction_type,t.currency_code,t.step_number
  LIMIT 1;

  IF FOUND THEN
    RAISE EXCEPTION
      'Cannot activate: role % has % active eligible approver(s), but % required for % / % step %',
      v_missing.role_code,
      v_missing.active_approvers,
      v_missing.required_approvals,
      v_missing.transaction_type,
      v_missing.currency_code,
      v_missing.step_number;
  END IF;

  SELECT * INTO v_active
  FROM governance.doa_policy_versions
  WHERE policy_code=v_policy.policy_code
    AND policy_status='ACTIVE'
    AND policy_version_id<>p_policy_version_id
  FOR UPDATE;

  IF FOUND THEN
    IF v_policy.effective_from<=v_active.effective_from THEN
      RAISE EXCEPTION 'New policy effective date must follow the currently active version';
    END IF;
    UPDATE governance.doa_policy_versions
    SET policy_status='RETIRED',effective_to=v_policy.effective_from-1
    WHERE policy_version_id=v_active.policy_version_id;
  END IF;

  UPDATE governance.doa_policy_versions
  SET policy_status='ACTIVE',effective_to=NULL
  WHERE policy_version_id=p_policy_version_id;

  INSERT INTO governance.doa_policy_events(
    policy_version_id,event_type,actor_user_id,reason,event_detail
  )
  VALUES(
    p_policy_version_id,'ACTIVATED',auth.uid(),
    'Board-approved policy version activated by a separate Board member',
    jsonb_build_object('approver_readiness_checked',true)
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.activate_doa_policy(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.activate_doa_policy(uuid) TO authenticated;


-- Read-only readiness view for governance administrators and Board approvers.
CREATE OR REPLACE FUNCTION public.list_doa_role_readiness()
RETURNS TABLE(
  role_code text,
  role_name text,
  scope_type text,
  active_holders integer,
  used_by_policy boolean
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_organisation_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.current_user_permissions(NULL::uuid) p
    WHERE p.permission_code IN (
      'governance.policies.read',
      'governance.policies.manage',
      'governance.policies.approve',
      'governance.approvals.read'
    )
  ) THEN
    RAISE EXCEPTION 'Governance policy read permission required' USING ERRCODE='42501';
  END IF;

  SELECT o.organisation_id INTO v_organisation_id
  FROM org.organisations o
  WHERE o.organisation_code='MAEL-HQ'
  LIMIT 1;

  RETURN QUERY
  SELECT
    r.role_code::text,
    r.role_name::text,
    r.scope_type::text,
    count(DISTINCT ur.user_id) FILTER (
      WHERE p.user_id IS NOT NULL
        AND (r.scope_type<>'ORGANISATION' OR m.user_id IS NOT NULL)
    )::integer AS active_holders,
    EXISTS (
      SELECT 1
      FROM governance.doa_approval_thresholds t
      JOIN governance.doa_policy_versions pv
        ON pv.policy_version_id=t.policy_version_id
      WHERE t.approver_role_id=r.role_id
        AND t.is_active
        AND pv.policy_status IN ('DRAFT','SUBMITTED','APPROVED','ACTIVE')
    ) AS used_by_policy
  FROM identity.roles r
  LEFT JOIN identity.user_roles ur
    ON ur.role_id=r.role_id
   AND ur.revoked_at IS NULL
   AND ur.effective_from<=now()
   AND (ur.effective_to IS NULL OR ur.effective_to>=now())
   AND (
     (r.scope_type='SYSTEM' AND ur.organisation_id IS NULL)
     OR
     (r.scope_type='ORGANISATION' AND ur.organisation_id=v_organisation_id)
   )
  LEFT JOIN identity.profiles p
    ON p.user_id=ur.user_id AND p.profile_status='ACTIVE'
  LEFT JOIN org.organisation_memberships m
    ON m.user_id=ur.user_id
   AND m.organisation_id=v_organisation_id
   AND m.membership_status='ACTIVE'
  WHERE r.is_active
  GROUP BY r.role_id,r.role_code,r.role_name,r.scope_type
  ORDER BY r.role_name;
END;
$function$;

REVOKE ALL ON FUNCTION public.list_doa_role_readiness() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_doa_role_readiness() TO authenticated;
