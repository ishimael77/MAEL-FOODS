-- MAEL FOODS governance foundation: Board-controlled DoA and 5x5 enterprise risk.
BEGIN;
CREATE SCHEMA IF NOT EXISTS governance;
CREATE TABLE IF NOT EXISTS governance.doa_policy_versions(
 policy_version_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),policy_code varchar(80) NOT NULL,policy_title varchar(200) NOT NULL,
 policy_description text,version_number integer NOT NULL CHECK(version_number>0),
 policy_status varchar(20) NOT NULL DEFAULT 'DRAFT' CHECK(policy_status IN ('DRAFT','SUBMITTED','APPROVED','REJECTED','ACTIVE','RETIRED')),
 effective_from date NOT NULL,effective_to date,
 proposed_by uuid NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 submitted_by uuid REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 approved_by uuid REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,approved_at timestamptz,
 board_resolution_reference varchar(160),decision_reason text,created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(policy_code,version_number),CHECK(effective_to IS NULL OR effective_to>=effective_from),
 CHECK(approved_by IS NULL OR approved_by<>proposed_by),CHECK(approved_by IS NULL OR approved_by<>submitted_by),
 CHECK((approved_by IS NULL AND approved_at IS NULL) OR (approved_by IS NOT NULL AND approved_at IS NOT NULL))
);
CREATE TABLE IF NOT EXISTS governance.doa_approval_thresholds(
 threshold_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),policy_version_id uuid NOT NULL REFERENCES governance.doa_policy_versions(policy_version_id) ON DELETE RESTRICT,
 transaction_type varchar(80) NOT NULL,currency_code varchar(3) NOT NULL REFERENCES core.currencies(currency_code) ON DELETE RESTRICT,
 minimum_amount numeric(20,4) NOT NULL CHECK(minimum_amount>=0),maximum_amount numeric(20,4),
 step_number integer NOT NULL CHECK(step_number>0),approver_role_id uuid NOT NULL REFERENCES identity.roles(role_id) ON DELETE RESTRICT,
 required_approvals integer NOT NULL DEFAULT 1 CHECK(required_approvals>0),is_active boolean NOT NULL DEFAULT true,created_at timestamptz NOT NULL DEFAULT now(),
 CHECK(maximum_amount IS NULL OR maximum_amount>=minimum_amount),UNIQUE(policy_version_id,transaction_type,currency_code,step_number)
);
CREATE TABLE IF NOT EXISTS governance.risk_register(
 risk_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),risk_code varchar(40) NOT NULL UNIQUE,risk_title varchar(200) NOT NULL,
 risk_description text NOT NULL,risk_category varchar(80) NOT NULL,owner_role_id uuid REFERENCES identity.roles(role_id) ON DELETE RESTRICT,
 inherent_likelihood smallint NOT NULL CHECK(inherent_likelihood BETWEEN 1 AND 5),inherent_impact smallint NOT NULL CHECK(inherent_impact BETWEEN 1 AND 5),
 inherent_score smallint GENERATED ALWAYS AS (inherent_likelihood*inherent_impact) STORED,existing_controls text,
 residual_likelihood smallint NOT NULL CHECK(residual_likelihood BETWEEN 1 AND 5),residual_impact smallint NOT NULL CHECK(residual_impact BETWEEN 1 AND 5),
 residual_score smallint GENERATED ALWAYS AS (residual_likelihood*residual_impact) STORED,mitigation_plan text,
 risk_status varchar(20) NOT NULL DEFAULT 'OPEN' CHECK(risk_status IN ('OPEN','TREATING','ACCEPTED','CLOSED')),
 review_due_date date,created_by uuid NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS governance.approval_requests(
 approval_request_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),transaction_type varchar(80) NOT NULL,transaction_id uuid NOT NULL,
 amount numeric(20,4) NOT NULL CHECK(amount>=0),currency_code varchar(3) NOT NULL REFERENCES core.currencies(currency_code) ON DELETE RESTRICT,
 policy_version_id uuid NOT NULL REFERENCES governance.doa_policy_versions(policy_version_id) ON DELETE RESTRICT,
 requested_by uuid NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 request_status varchar(20) NOT NULL DEFAULT 'PENDING' CHECK(request_status IN ('PENDING','APPROVED','REJECTED','CANCELLED')),
 current_step integer NOT NULL DEFAULT 1 CHECK(current_step>0),created_at timestamptz NOT NULL DEFAULT now(),
 updated_at timestamptz NOT NULL DEFAULT now(),UNIQUE(transaction_type,transaction_id)
);
CREATE TABLE IF NOT EXISTS governance.approval_events(
 approval_event_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),approval_request_id uuid NOT NULL REFERENCES governance.approval_requests(approval_request_id) ON DELETE RESTRICT,
 step_number integer NOT NULL CHECK(step_number>0),decision varchar(20) NOT NULL CHECK(decision IN ('APPROVED','REJECTED','RETURNED')),
 reason text NOT NULL CHECK(btrim(reason)<>''),actor_user_id uuid NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS doa_policy_status_idx ON governance.doa_policy_versions(policy_code,policy_status,effective_from);
CREATE INDEX IF NOT EXISTS doa_threshold_lookup_idx ON governance.doa_approval_thresholds(policy_version_id,transaction_type,currency_code,minimum_amount,maximum_amount);
CREATE INDEX IF NOT EXISTS risk_register_status_idx ON governance.risk_register(risk_status,risk_category);
CREATE INDEX IF NOT EXISTS approval_requests_status_idx ON governance.approval_requests(request_status,created_at DESC);
ALTER TABLE governance.doa_policy_versions ENABLE ROW LEVEL SECURITY;ALTER TABLE governance.doa_policy_versions FORCE ROW LEVEL SECURITY;
ALTER TABLE governance.doa_approval_thresholds ENABLE ROW LEVEL SECURITY;ALTER TABLE governance.doa_approval_thresholds FORCE ROW LEVEL SECURITY;
ALTER TABLE governance.risk_register ENABLE ROW LEVEL SECURITY;ALTER TABLE governance.risk_register FORCE ROW LEVEL SECURITY;
ALTER TABLE governance.approval_requests ENABLE ROW LEVEL SECURITY;ALTER TABLE governance.approval_requests FORCE ROW LEVEL SECURITY;
ALTER TABLE governance.approval_events ENABLE ROW LEVEL SECURITY;ALTER TABLE governance.approval_events FORCE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA governance FROM PUBLIC,anon,authenticated;
INSERT INTO identity.permissions(permission_code,permission_name,domain_code,resource_code,action_code,permission_description,is_sensitive)
VALUES
('governance.policies.read','View governance policies','GOVERNANCE','POLICIES','READ','View Delegation of Authority policies and versions.',false),
('governance.policies.manage','Propose governance policies','GOVERNANCE','POLICIES','MANAGE','Draft and submit policy versions for Board decision.',true),
('governance.policies.approve','Approve governance policies','GOVERNANCE','POLICIES','APPROVE','Board-level policy approval and activation.',true),
('governance.approvals.read','View approval register','GOVERNANCE','APPROVALS','READ','View approval requests and decisions.',false),
('governance.risks.read','View enterprise risk register','GOVERNANCE','RISKS','READ','View enterprise risks and treatment plans.',false),
('governance.risks.manage','Manage enterprise risk register','GOVERNANCE','RISKS','MANAGE','Create and update enterprise risk assessments.',true)
ON CONFLICT(permission_code) DO UPDATE SET permission_name=EXCLUDED.permission_name,permission_description=EXCLUDED.permission_description,is_active=true;
INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id FROM identity.roles r CROSS JOIN identity.permissions p
WHERE (r.role_code IN ('PLATFORM_ADMIN','MANAGING_DIRECTOR','FINANCE_MANAGER','INTERNAL_AUDITOR','BOARD_MEMBER') AND p.permission_code IN ('governance.policies.read','governance.approvals.read','governance.risks.read'))
 OR (r.role_code IN ('MANAGING_DIRECTOR','FINANCE_MANAGER') AND p.permission_code='governance.policies.manage')
 OR (r.role_code='BOARD_MEMBER' AND p.permission_code='governance.policies.approve')
 OR (r.role_code IN ('MANAGING_DIRECTOR','OPERATIONS_MANAGER','FINANCE_MANAGER','PROCUREMENT_MANAGER','LOGISTICS_MANAGER','SALES_MANAGER','HR_MANAGER') AND p.permission_code='governance.risks.manage')
ON CONFLICT DO NOTHING;
CREATE OR REPLACE FUNCTION public.list_governance_workspace()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_result jsonb;v_policy_read boolean;v_approval_read boolean;v_risk_read boolean;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 v_policy_read:=EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code IN ('governance.policies.read','governance.policies.manage','governance.policies.approve'));
 v_approval_read:=EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='governance.approvals.read');
 v_risk_read:=EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code IN ('governance.risks.read','governance.risks.manage'));
 IF NOT(v_policy_read OR v_approval_read OR v_risk_read) THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 SELECT jsonb_build_object(
 'policies',CASE WHEN v_policy_read THEN COALESCE((SELECT jsonb_agg(jsonb_build_object('policy_version_id',p.policy_version_id,'policy_code',p.policy_code,'policy_title',p.policy_title,'version_number',p.version_number,'policy_status',p.policy_status,'effective_from',p.effective_from,'effective_to',p.effective_to,'proposed_by',p.proposed_by,'submitted_by',p.submitted_by,'approved_by',p.approved_by,'approved_at',p.approved_at,'board_resolution_reference',p.board_resolution_reference,'decision_reason',p.decision_reason,'threshold_count',(SELECT count(*) FROM governance.doa_approval_thresholds t WHERE t.policy_version_id=p.policy_version_id)) ORDER BY p.created_at DESC) FROM governance.doa_policy_versions p),'[]'::jsonb) ELSE '[]'::jsonb END,
 'thresholds',CASE WHEN v_policy_read THEN COALESCE((SELECT jsonb_agg(jsonb_build_object('threshold_id',t.threshold_id,'policy_version_id',t.policy_version_id,'transaction_type',t.transaction_type,'currency_code',t.currency_code,'minimum_amount',t.minimum_amount,'maximum_amount',t.maximum_amount,'step_number',t.step_number,'approver_role',r.role_code,'required_approvals',t.required_approvals,'is_active',t.is_active) ORDER BY t.transaction_type,t.currency_code,t.step_number) FROM governance.doa_approval_thresholds t JOIN identity.roles r ON r.role_id=t.approver_role_id),'[]'::jsonb) ELSE '[]'::jsonb END,
 'approval_requests',CASE WHEN v_approval_read THEN COALESCE((SELECT jsonb_agg(jsonb_build_object('approval_request_id',a.approval_request_id,'transaction_type',a.transaction_type,'transaction_id',a.transaction_id,'amount',a.amount,'currency_code',a.currency_code,'request_status',a.request_status,'current_step',a.current_step,'created_at',a.created_at) ORDER BY a.created_at DESC) FROM governance.approval_requests a),'[]'::jsonb) ELSE '[]'::jsonb END,
 'risks',CASE WHEN v_risk_read THEN COALESCE((SELECT jsonb_agg(jsonb_build_object('risk_id',r.risk_id,'risk_code',r.risk_code,'risk_title',r.risk_title,'risk_description',r.risk_description,'risk_category',r.risk_category,'owner_role',ro.role_code,'inherent_likelihood',r.inherent_likelihood,'inherent_impact',r.inherent_impact,'inherent_score',r.inherent_score,'existing_controls',r.existing_controls,'residual_likelihood',r.residual_likelihood,'residual_impact',r.residual_impact,'residual_score',r.residual_score,'mitigation_plan',r.mitigation_plan,'risk_status',r.risk_status,'review_due_date',r.review_due_date) ORDER BY r.inherent_score DESC,r.risk_code) FROM governance.risk_register r LEFT JOIN identity.roles ro ON ro.role_id=r.owner_role_id),'[]'::jsonb) ELSE '[]'::jsonb END,
 'roles',COALESCE((SELECT jsonb_agg(jsonb_build_object('role_code',r.role_code,'role_name',r.role_name) ORDER BY r.role_name) FROM identity.roles r WHERE r.is_active),'[]'::jsonb)
 ) INTO v_result;
 RETURN v_result;
END;
$function$;
CREATE OR REPLACE FUNCTION public.create_doa_policy_draft(p_policy_code text,p_policy_title text,p_policy_description text,p_effective_from date)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_id uuid;v_version integer;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='governance.policies.manage') THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 IF nullif(btrim(p_policy_code),'') IS NULL OR nullif(btrim(p_policy_title),'') IS NULL OR p_effective_from IS NULL THEN RAISE EXCEPTION 'Policy code, title and effective date are required'; END IF;
 SELECT COALESCE(max(version_number),0)+1 INTO v_version FROM governance.doa_policy_versions WHERE policy_code=upper(btrim(p_policy_code));
 INSERT INTO governance.doa_policy_versions(policy_code,policy_title,policy_description,version_number,effective_from,proposed_by)
 VALUES(upper(btrim(p_policy_code)),btrim(p_policy_title),p_policy_description,v_version,p_effective_from,auth.uid()) RETURNING policy_version_id INTO v_id;
 RETURN v_id;
END;
$function$;
CREATE OR REPLACE FUNCTION public.save_doa_threshold(p_policy_version_id uuid,p_transaction_type text,p_currency_code text,p_minimum_amount numeric,p_maximum_amount numeric,p_step_number integer,p_approver_role_code text,p_required_approvals integer)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_id uuid;v_role_id uuid;v_policy governance.doa_policy_versions%ROWTYPE;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='governance.policies.manage') THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO v_policy FROM governance.doa_policy_versions WHERE policy_version_id=p_policy_version_id FOR UPDATE;
 IF NOT FOUND OR v_policy.policy_status<>'DRAFT' THEN RAISE EXCEPTION 'Only draft policy versions can be configured'; END IF;
 SELECT role_id INTO v_role_id FROM identity.roles WHERE role_code=upper(btrim(p_approver_role_code)) AND is_active;
 IF v_role_id IS NULL THEN RAISE EXCEPTION 'Approver role is not active'; END IF;
 IF p_minimum_amount IS NULL OR p_minimum_amount<0 OR (p_maximum_amount IS NOT NULL AND p_maximum_amount<p_minimum_amount) OR p_step_number IS NULL OR p_step_number<=0 OR p_required_approvals IS NULL OR p_required_approvals<=0 THEN RAISE EXCEPTION 'Invalid threshold range or approval step'; END IF;
 IF EXISTS(SELECT 1 FROM governance.doa_approval_thresholds t WHERE t.policy_version_id=p_policy_version_id AND t.transaction_type=upper(btrim(p_transaction_type)) AND t.currency_code=p_currency_code AND t.is_active AND numrange(t.minimum_amount,t.maximum_amount,'[]') && numrange(p_minimum_amount,p_maximum_amount,'[]') AND t.step_number<>p_step_number) THEN RAISE EXCEPTION 'Approval amount ranges cannot overlap within a transaction type and currency'; END IF;
 INSERT INTO governance.doa_approval_thresholds(policy_version_id,transaction_type,currency_code,minimum_amount,maximum_amount,step_number,approver_role_id,required_approvals)
 VALUES(p_policy_version_id,upper(btrim(p_transaction_type)),p_currency_code,p_minimum_amount,p_maximum_amount,p_step_number,v_role_id,p_required_approvals)
 ON CONFLICT(policy_version_id,transaction_type,currency_code,step_number) DO UPDATE SET minimum_amount=EXCLUDED.minimum_amount,maximum_amount=EXCLUDED.maximum_amount,approver_role_id=EXCLUDED.approver_role_id,required_approvals=EXCLUDED.required_approvals,is_active=true
 RETURNING threshold_id INTO v_id;
 RETURN v_id;
END;
$function$;
CREATE OR REPLACE FUNCTION public.submit_doa_policy_for_board(p_policy_version_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='governance.policies.manage') THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM governance.doa_approval_thresholds t WHERE t.policy_version_id=p_policy_version_id AND t.is_active) THEN RAISE EXCEPTION 'At least one approval threshold is required'; END IF;
 UPDATE governance.doa_policy_versions SET policy_status='SUBMITTED',submitted_by=auth.uid()
 WHERE policy_version_id=p_policy_version_id AND policy_status='DRAFT' AND proposed_by<>auth.uid();
 IF NOT FOUND THEN RAISE EXCEPTION 'Policy must be a draft and submitter must differ from proposer'; END IF;
END;
$function$;
CREATE OR REPLACE FUNCTION public.board_decide_doa_policy(p_policy_version_id uuid,p_decision text,p_reason text,p_resolution_reference text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='governance.policies.approve') THEN RAISE EXCEPTION 'Board approval permission required' USING ERRCODE='42501'; END IF;
 IF p_decision NOT IN ('APPROVE','REJECT') OR nullif(btrim(p_reason),'') IS NULL THEN RAISE EXCEPTION 'A decision and reason are required'; END IF;
 UPDATE governance.doa_policy_versions SET policy_status=CASE p_decision WHEN 'APPROVE' THEN 'APPROVED' ELSE 'REJECTED' END,
 approved_by=CASE WHEN p_decision='APPROVE' THEN auth.uid() ELSE NULL END,approved_at=CASE WHEN p_decision='APPROVE' THEN now() ELSE NULL END,
 board_resolution_reference=nullif(btrim(p_resolution_reference),''),decision_reason=btrim(p_reason)
 WHERE policy_version_id=p_policy_version_id AND policy_status='SUBMITTED' AND proposed_by<>auth.uid() AND submitted_by<>auth.uid();
 IF NOT FOUND THEN RAISE EXCEPTION 'Board cannot decide own proposal or a policy that is not submitted'; END IF;
END;
$function$;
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
REVOKE ALL ON FUNCTION public.list_governance_workspace() FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.create_doa_policy_draft(text,text,text,date) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.save_doa_threshold(uuid,text,text,numeric,numeric,integer,text,integer) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.submit_doa_policy_for_board(uuid) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.board_decide_doa_policy(uuid,text,text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.activate_doa_policy(uuid) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.create_enterprise_risk(text,text,text,text,text,smallint,smallint,text,smallint,smallint,text,date) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.list_governance_workspace() TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_doa_policy_draft(text,text,text,date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.save_doa_threshold(uuid,text,text,numeric,numeric,integer,text,integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.submit_doa_policy_for_board(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.board_decide_doa_policy(uuid,text,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.activate_doa_policy(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_enterprise_risk(text,text,text,text,text,smallint,smallint,text,smallint,smallint,text,date) TO authenticated;
COMMIT;