-- Stage 2: harden Delegation of Authority amount bands and approval execution.
-- Safe to deploy only after this migration is reviewed in a non-production database.
-- No policy, threshold, role assignment, approval request, or monetary limit is seeded.

BEGIN;

-- The original foundation schema allowed only one threshold row per transaction,
-- currency and step. That prevented separate amount bands at the same step.
-- Replace it with uniqueness per amount band and step.
ALTER TABLE governance.doa_approval_thresholds
  DROP CONSTRAINT IF EXISTS doa_approval_thresholds_policy_version_id_transaction_type_currency_code_step_number_key;

CREATE UNIQUE INDEX IF NOT EXISTS doa_approval_thresholds_band_step_unique
  ON governance.doa_approval_thresholds (
    policy_version_id,
    transaction_type,
    currency_code,
    minimum_amount,
    maximum_amount,
    step_number
  ) NULLS NOT DISTINCT;

-- A threshold band may intentionally recur at several approval steps (for example,
-- Finance Manager at step 1 and Managing Director at step 2). Overlap is prohibited
-- only between different amount bands at the SAME step.
CREATE OR REPLACE FUNCTION public.save_doa_threshold(
  p_policy_version_id uuid,
  p_transaction_type text,
  p_currency_code text,
  p_minimum_amount numeric,
  p_maximum_amount numeric,
  p_step_number integer,
  p_approver_role_code text,
  p_required_approvals integer
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_id uuid;
  v_role_id uuid;
  v_policy governance.doa_policy_versions%ROWTYPE;
  v_transaction_type text := upper(btrim(p_transaction_type));
  v_role_code text := upper(btrim(p_approver_role_code));
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.current_user_permissions(NULL::uuid) p
    WHERE p.permission_code='governance.policies.manage'
  ) THEN
    RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501';
  END IF;

  IF v_transaction_type IS NULL OR v_transaction_type=''
     OR p_currency_code IS NULL OR btrim(p_currency_code)=''
     OR v_role_code IS NULL OR v_role_code='' THEN
    RAISE EXCEPTION 'Transaction type, currency and approver role are required';
  END IF;

  SELECT * INTO v_policy
  FROM governance.doa_policy_versions
  WHERE policy_version_id=p_policy_version_id
  FOR UPDATE;

  IF NOT FOUND OR v_policy.policy_status<>'DRAFT' THEN
    RAISE EXCEPTION 'Only draft policy versions can be configured';
  END IF;

  SELECT role_id INTO v_role_id
  FROM identity.roles
  WHERE role_code=v_role_code AND is_active;

  IF v_role_id IS NULL THEN
    RAISE EXCEPTION 'Approver role is not active';
  END IF;

  IF p_minimum_amount IS NULL OR p_minimum_amount<0
     OR (p_maximum_amount IS NOT NULL AND p_maximum_amount<p_minimum_amount)
     OR p_step_number IS NULL OR p_step_number<=0
     OR p_required_approvals IS NULL OR p_required_approvals<=0 THEN
    RAISE EXCEPTION 'Invalid threshold range, step or required approval count';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM governance.doa_approval_thresholds t
    WHERE t.policy_version_id=p_policy_version_id
      AND t.transaction_type=v_transaction_type
      AND t.currency_code=upper(btrim(p_currency_code))
      AND t.step_number=p_step_number
      AND t.is_active
      AND numrange(t.minimum_amount,t.maximum_amount,'[]')
          && numrange(p_minimum_amount,p_maximum_amount,'[]')
      AND NOT (
        t.minimum_amount=p_minimum_amount
        AND t.maximum_amount IS NOT DISTINCT FROM p_maximum_amount
      )
  ) THEN
    RAISE EXCEPTION 'Amount bands cannot overlap within the same transaction type, currency and approval step';
  END IF;

  INSERT INTO governance.doa_approval_thresholds(
    policy_version_id,transaction_type,currency_code,minimum_amount,
    maximum_amount,step_number,approver_role_id,required_approvals
  )
  VALUES(
    p_policy_version_id,v_transaction_type,upper(btrim(p_currency_code)),
    p_minimum_amount,p_maximum_amount,p_step_number,v_role_id,p_required_approvals
  )
  ON CONFLICT (
    policy_version_id,
    transaction_type,
    currency_code,
    minimum_amount,
    maximum_amount,
    step_number
  )
  DO UPDATE SET
    minimum_amount=EXCLUDED.minimum_amount,
    maximum_amount=EXCLUDED.maximum_amount,
    approver_role_id=EXCLUDED.approver_role_id,
    required_approvals=EXCLUDED.required_approvals,
    is_active=true
  RETURNING threshold_id INTO v_id;

  INSERT INTO governance.doa_policy_events(
    policy_version_id,event_type,actor_user_id,reason,event_detail
  )
  VALUES(
    p_policy_version_id,'THRESHOLD_CONFIGURED',auth.uid(),
    'Approval threshold configured',
    jsonb_build_object(
      'transaction_type',v_transaction_type,
      'currency_code',upper(btrim(p_currency_code)),
      'minimum_amount',p_minimum_amount,
      'maximum_amount',p_maximum_amount,
      'step_number',p_step_number,
      'approver_role',v_role_code,
      'required_approvals',p_required_approvals
    )
  );

  RETURN v_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.save_doa_threshold(uuid,text,text,numeric,numeric,integer,text,integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_doa_threshold(uuid,text,text,numeric,numeric,integer,text,integer) TO authenticated;


-- A configured amount band must have a contiguous approval chain starting at step 1.
-- This is checked at activation, so a draft can be built incrementally.
CREATE OR REPLACE FUNCTION governance.guard_doa_policy_activation_steps()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_invalid record;
BEGIN
  IF NEW.policy_status='ACTIVE' AND OLD.policy_status IS DISTINCT FROM 'ACTIVE' THEN
    SELECT
      t.transaction_type,
      t.currency_code,
      t.minimum_amount,
      t.maximum_amount,
      min(t.step_number) AS first_step,
      max(t.step_number) AS last_step,
      count(DISTINCT t.step_number) AS step_count
    INTO v_invalid
    FROM governance.doa_approval_thresholds t
    WHERE t.policy_version_id=NEW.policy_version_id
      AND t.is_active
    GROUP BY t.transaction_type,t.currency_code,t.minimum_amount,t.maximum_amount
    HAVING min(t.step_number)<>1
       OR max(t.step_number)<>count(DISTINCT t.step_number)
    ORDER BY t.transaction_type,t.currency_code,t.minimum_amount
    LIMIT 1;

    IF FOUND THEN
      RAISE EXCEPTION
        'Cannot activate: approval steps for % / % amount band % to % must be sequential from step 1',
        v_invalid.transaction_type,v_invalid.currency_code,
        v_invalid.minimum_amount,v_invalid.maximum_amount;
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS doa_policy_activation_steps_guard ON governance.doa_policy_versions;
CREATE TRIGGER doa_policy_activation_steps_guard
BEFORE UPDATE OF policy_status ON governance.doa_policy_versions
FOR EACH ROW
EXECUTE FUNCTION governance.guard_doa_policy_activation_steps();

REVOKE ALL ON FUNCTION governance.guard_doa_policy_activation_steps() FROM PUBLIC, anon;


-- Revalidate the amount band and transaction snapshot at every approval decision.
-- The request row lock serializes decisions; the requester and previous approvers
-- are excluded from subsequent steps, and each decision requires an audit reason.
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
  v_po procurement.purchase_orders%ROWTYPE;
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

  IF NOT FOUND OR v_request.request_status<>'PENDING'
     OR v_request.transaction_type<>'PURCHASE_ORDER' THEN
    RAISE EXCEPTION 'Pending purchase order approval request not found';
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

  SELECT * INTO v_po
  FROM procurement.purchase_orders
  WHERE purchase_order_id=v_request.transaction_id
  FOR UPDATE;

  IF NOT FOUND OR v_po.order_status<>'PENDING_APPROVAL'
     OR v_po.currency_code<>v_request.currency_code
     OR v_po.grand_total<>v_request.amount THEN
    RAISE EXCEPTION 'Purchase order no longer matches the submitted approval snapshot';
  END IF;

  IF v_po.created_by=auth.uid() THEN
    RAISE EXCEPTION 'Maker-checker: purchase order creator cannot approve or reject the transaction'
      USING ERRCODE='42501';
  END IF;

  SELECT * INTO v_threshold
  FROM governance.doa_approval_thresholds t
  WHERE t.policy_version_id=v_request.policy_version_id
    AND t.transaction_type=v_request.transaction_type
    AND t.currency_code=v_request.currency_code
    AND t.step_number=v_request.current_step
    AND t.is_active
    AND v_request.amount>=t.minimum_amount
    AND (t.maximum_amount IS NULL OR v_request.amount<=t.maximum_amount);

  IF NOT FOUND THEN
    RAISE EXCEPTION 'No active threshold covers this transaction amount at the current approval step';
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
      ON pm.permission_id=rp.permission_id AND pm.is_active
    WHERE rp.role_id=v_threshold.approver_role_id
      AND pm.permission_code='governance.approvals.decide'
  ) THEN
    RAISE EXCEPTION 'Configured approver role does not have approval decision permission'
      USING ERRCODE='42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM identity.user_roles ur
    JOIN identity.profiles profile
      ON profile.user_id=ur.user_id AND profile.profile_status='ACTIVE'
    WHERE ur.user_id=auth.uid()
      AND ur.role_id=v_threshold.approver_role_id
      AND ur.revoked_at IS NULL
      AND ur.effective_from<=now()
      AND (ur.effective_to IS NULL OR ur.effective_to>now())
      AND (
        (v_approver_scope='SYSTEM' AND ur.organisation_id IS NULL)
        OR (
          v_approver_scope='ORGANISATION'
          AND v_organisation_id IS NOT NULL
          AND ur.organisation_id=v_organisation_id
          AND EXISTS (
            SELECT 1 FROM org.organisation_memberships m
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
    p_approval_request_id,v_request.current_step,
    CASE p_decision WHEN 'APPROVE' THEN 'APPROVED' ELSE 'REJECTED' END,
    btrim(p_reason),auth.uid()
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

  SELECT min(t.step_number) INTO v_next_step
  FROM governance.doa_approval_thresholds t
  WHERE t.policy_version_id=v_request.policy_version_id
    AND t.transaction_type=v_request.transaction_type
    AND t.currency_code=v_request.currency_code
    AND t.is_active
    AND t.step_number>v_request.current_step
    AND v_request.amount>=t.minimum_amount
    AND (t.maximum_amount IS NULL OR v_request.amount<=t.maximum_amount);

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

-- Governance UI readiness register: only roles with approval-decision authority
-- are shown, and holder counts include only active users with correctly scoped
-- role assignments and active MAEL-HQ membership where organisation-scoped.
CREATE OR REPLACE FUNCTION public.list_doa_role_readiness()
RETURNS TABLE (
  role_code text,
  role_name text,
  scope_type text,
  active_holders bigint,
  used_by_policy boolean
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_organisation_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  SELECT o.organisation_id INTO v_organisation_id
  FROM org.organisations o
  WHERE o.organisation_code = 'MAEL-HQ'
  LIMIT 1;

  IF v_organisation_id IS NULL OR NOT EXISTS (
    SELECT 1
    FROM identity.current_user_permissions(v_organisation_id) p
    WHERE p.permission_code IN (
      'governance.policies.read',
      'governance.policies.manage',
      'governance.policies.approve'
    )
  ) THEN
    RAISE EXCEPTION 'Governance policy read permission required'
      USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT
    r.role_code::text,
    r.role_name::text,
    r.scope_type::text,
    count(DISTINCT ur.user_id) FILTER (
      WHERE profile.user_id IS NOT NULL
        AND (
          (r.scope_type = 'SYSTEM' AND ur.organisation_id IS NULL)
          OR (
            r.scope_type = 'ORGANISATION'
            AND ur.organisation_id = v_organisation_id
            AND membership.user_id IS NOT NULL
          )
        )
    )::bigint AS active_holders,
    EXISTS (
      SELECT 1
      FROM governance.doa_approval_thresholds t
      WHERE t.approver_role_id = r.role_id
        AND t.is_active
    ) AS used_by_policy
  FROM identity.roles r
  JOIN identity.role_permissions rp ON rp.role_id = r.role_id
  JOIN identity.permissions permission
    ON permission.permission_id = rp.permission_id
   AND permission.permission_code = 'governance.approvals.decide'
   AND permission.is_active
  LEFT JOIN identity.user_roles ur
    ON ur.role_id = r.role_id
   AND ur.revoked_at IS NULL
   AND ur.effective_from <= now()
   AND (ur.effective_to IS NULL OR ur.effective_to > now())
  LEFT JOIN identity.profiles profile
    ON profile.user_id = ur.user_id
   AND profile.profile_status = 'ACTIVE'
  LEFT JOIN org.organisation_memberships membership
    ON membership.user_id = ur.user_id
   AND membership.organisation_id = v_organisation_id
   AND membership.membership_status = 'ACTIVE'
   AND membership.revoked_at IS NULL
   AND membership.effective_from <= now()
   AND (membership.effective_to IS NULL OR membership.effective_to > now())
  WHERE r.is_active
  GROUP BY r.role_id, r.role_code, r.role_name, r.scope_type
  ORDER BY r.role_name;
END;
$function$;

REVOKE ALL ON FUNCTION public.list_doa_role_readiness() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_doa_role_readiness() TO authenticated;

COMMIT;
