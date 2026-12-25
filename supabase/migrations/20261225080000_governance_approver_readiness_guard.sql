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
        AND EXISTS (
          SELECT 1 FROM identity.role_permissions rp
          JOIN identity.permissions pm ON pm.permission_id=rp.permission_id AND pm.is_active
          WHERE rp.role_id=r.role_id AND pm.permission_code='governance.approvals.decide'
        )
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
  GROUP BY t.transaction_type,t.currency_code,t.step_number,t.required_approvals,r.role_id,r.role_code
  HAVING count(DISTINCT ur.user_id) FILTER (
    WHERE p.user_id IS NOT NULL
      AND (r.scope_type<>'ORGANISATION' OR m.user_id IS NOT NULL)
      AND EXISTS (
        SELECT 1 FROM identity.role_permissions rp
        JOIN identity.permissions pm ON pm.permission_id=rp.permission_id AND pm.is_active
        WHERE rp.role_id=r.role_id AND pm.permission_code='governance.approvals.decide'
      )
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
        AND EXISTS (
          SELECT 1 FROM identity.role_permissions rp
          JOIN identity.permissions pm ON pm.permission_id=rp.permission_id AND pm.is_active
          WHERE rp.role_id=r.role_id AND pm.permission_code='governance.approvals.decide'
        )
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


-- Enforce approver-role permission and MAEL-HQ scope at decision time.
-- This closes the gap where a user could hold the threshold role in another
-- organisation while obtaining the generic decision permission elsewhere.
CREATE OR REPLACE FUNCTION public.decide_purchase_order_approval(
  p_approval_request_id uuid,
  p_decision text,
  p_reason text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_request governance.approval_requests%ROWTYPE;
  v_threshold governance.doa_approval_thresholds%ROWTYPE;
  v_approvals integer;
  v_next_step integer;
  v_approver_scope text;
  v_organisation_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.current_user_permissions(NULL::uuid) p
    WHERE p.permission_code='governance.approvals.decide'
  ) THEN
    RAISE EXCEPTION 'Approval decision permission required' USING ERRCODE='42501';
  END IF;

  IF p_decision NOT IN ('APPROVE','REJECT')
     OR nullif(btrim(p_reason),'') IS NULL THEN
    RAISE EXCEPTION 'A decision and reason are required';
  END IF;

  SELECT * INTO v_request
  FROM governance.approval_requests
  WHERE approval_request_id=p_approval_request_id
  FOR UPDATE;

  IF NOT FOUND OR v_request.request_status<>'PENDING' THEN
    RAISE EXCEPTION 'Approval request is not pending';
  END IF;

  IF v_request.requested_by=auth.uid() THEN
    RAISE EXCEPTION 'Maker-checker: requester cannot approve or reject own transaction'
      USING ERRCODE='42501';
  END IF;

  IF EXISTS (
    SELECT 1 FROM governance.approval_events e
    WHERE e.approval_request_id=p_approval_request_id
      AND e.actor_user_id=auth.uid()
  ) THEN
    RAISE EXCEPTION 'The same user cannot approve multiple steps of one transaction'
      USING ERRCODE='42501';
  END IF;

  SELECT * INTO v_threshold
  FROM governance.doa_approval_thresholds t
  WHERE t.policy_version_id=v_request.policy_version_id
    AND t.transaction_type=v_request.transaction_type
    AND t.currency_code=v_request.currency_code
    AND t.step_number=v_request.current_step
    AND t.is_active;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'No active approver threshold exists for current step';
  END IF;

  SELECT organisation_id INTO v_organisation_id
  FROM org.organisations
  WHERE organisation_code='MAEL-HQ'
  LIMIT 1;

  SELECT r.scope_type INTO v_approver_scope
  FROM identity.roles r
  WHERE r.role_id=v_threshold.approver_role_id
    AND r.is_active;

  IF v_approver_scope IS NULL THEN
    RAISE EXCEPTION 'Approver role is not active';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM identity.role_permissions rp
    JOIN identity.permissions pm
      ON pm.permission_id=rp.permission_id
     AND pm.is_active
    WHERE rp.role_id=v_threshold.approver_role_id
      AND pm.permission_code='governance.approvals.decide'
  ) THEN
    RAISE EXCEPTION 'The configured approver role does not have approval decision permission'
      USING ERRCODE='42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM identity.user_roles ur
    JOIN identity.profiles profile
      ON profile.user_id=ur.user_id
     AND profile.profile_status='ACTIVE'
    WHERE ur.user_id=auth.uid()
      AND ur.role_id=v_threshold.approver_role_id
      AND ur.revoked_at IS NULL
      AND ur.effective_from<=now()
      AND (ur.effective_to IS NULL OR ur.effective_to>now())
      AND (
        (v_approver_scope='SYSTEM' AND ur.organisation_id IS NULL)
        OR
        (
          v_approver_scope='ORGANISATION'
          AND v_organisation_id IS NOT NULL
          AND ur.organisation_id=v_organisation_id
          AND EXISTS (
            SELECT 1
            FROM org.organisation_memberships m
            WHERE m.user_id=ur.user_id
              AND m.organisation_id=v_organisation_id
              AND m.membership_status='ACTIVE'
          )
        )
      )
  ) THEN
    RAISE EXCEPTION 'User does not hold the correctly scoped active role authorised for this approval step'
      USING ERRCODE='42501';
  END IF;

  INSERT INTO governance.approval_events(
    approval_request_id,step_number,decision,reason,actor_user_id
  )
  VALUES(
    p_approval_request_id,
    v_request.current_step,
    CASE p_decision WHEN 'APPROVE' THEN 'APPROVED' ELSE 'REJECTED' END,
    btrim(p_reason),
    auth.uid()
  );

  IF p_decision='REJECT' THEN
    UPDATE governance.approval_requests
    SET request_status='REJECTED',updated_at=now()
    WHERE approval_request_id=p_approval_request_id;

    UPDATE procurement.purchase_orders
    SET order_status='DRAFT',submitted_at=NULL,approved_by=NULL,approved_at=NULL
    WHERE purchase_order_id=v_request.transaction_id;
    RETURN;
  END IF;

  SELECT count(*) INTO v_approvals
  FROM governance.approval_events e
  WHERE e.approval_request_id=p_approval_request_id
    AND e.step_number=v_request.current_step
    AND e.decision='APPROVED';

  IF v_approvals<v_threshold.required_approvals THEN
    RETURN;
  END IF;

  SELECT min(step_number) INTO v_next_step
  FROM governance.doa_approval_thresholds t
  WHERE t.policy_version_id=v_request.policy_version_id
    AND t.transaction_type=v_request.transaction_type
    AND t.currency_code=v_request.currency_code
    AND t.is_active
    AND t.step_number>v_request.current_step;

  IF v_next_step IS NOT NULL THEN
    UPDATE governance.approval_requests
    SET current_step=v_next_step,updated_at=now()
    WHERE approval_request_id=p_approval_request_id;
    RETURN;
  END IF;

  UPDATE governance.approval_requests
  SET request_status='APPROVED',updated_at=now()
  WHERE approval_request_id=p_approval_request_id;

  UPDATE procurement.purchase_orders
  SET order_status='APPROVED',approved_by=auth.uid(),approved_at=now()
  WHERE purchase_order_id=v_request.transaction_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.decide_purchase_order_approval(uuid,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.decide_purchase_order_approval(uuid,text,text) TO authenticated;
