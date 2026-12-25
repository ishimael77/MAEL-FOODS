-- Record every Delegation of Authority proposal, configuration, submission and Board decision.
BEGIN;
ALTER TABLE governance.doa_policy_versions
 ADD COLUMN IF NOT EXISTS decided_by uuid REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 ADD COLUMN IF NOT EXISTS decided_at timestamptz;
CREATE TABLE IF NOT EXISTS governance.doa_policy_events(
 policy_event_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 policy_version_id uuid NOT NULL REFERENCES governance.doa_policy_versions(policy_version_id) ON DELETE RESTRICT,
 event_type varchar(30) NOT NULL CHECK(event_type IN ('CREATED','THRESHOLD_CONFIGURED','SUBMITTED','APPROVED','REJECTED','ACTIVATED','RETIRED')),
 actor_user_id uuid NOT NULL REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
 reason text NOT NULL CHECK(btrim(reason)<>''),event_detail jsonb NOT NULL DEFAULT '{}'::jsonb,created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS doa_policy_events_history_idx ON governance.doa_policy_events(policy_version_id,created_at DESC);
ALTER TABLE governance.doa_policy_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE governance.doa_policy_events FORCE ROW LEVEL SECURITY;
REVOKE ALL ON governance.doa_policy_events FROM PUBLIC,anon,authenticated;
DO $patch$
DECLARE d text;
BEGIN
 SELECT pg_get_functiondef('public.create_doa_policy_draft(text,text,text,date)'::regprocedure) INTO d;
 d:=replace(d,' RETURN v_id;',' INSERT INTO governance.doa_policy_events(policy_version_id,event_type,actor_user_id,reason,event_detail) VALUES(v_id,''CREATED'',auth.uid(),''Draft policy version created'',jsonb_build_object(''policy_code'',upper(btrim(p_policy_code)),''version_number'',v_version));
 RETURN v_id;');
 EXECUTE d;
 SELECT pg_get_functiondef('public.save_doa_threshold(uuid,text,text,numeric,numeric,integer,text,integer)'::regprocedure) INTO d;
 d:=replace(d,' RETURN v_id;',' INSERT INTO governance.doa_policy_events(policy_version_id,event_type,actor_user_id,reason,event_detail) VALUES(p_policy_version_id,''THRESHOLD_CONFIGURED'',auth.uid(),''Approval threshold configured'',jsonb_build_object(''transaction_type'',upper(btrim(p_transaction_type)),''currency_code'',p_currency_code,''minimum_amount'',p_minimum_amount,''maximum_amount'',p_maximum_amount,''step_number'',p_step_number,''approver_role'',upper(btrim(p_approver_role_code))));
 RETURN v_id;');
 EXECUTE d;
 SELECT pg_get_functiondef('public.submit_doa_policy_for_board(uuid)'::regprocedure) INTO d;
 d:=replace(d,' IF NOT FOUND THEN RAISE EXCEPTION ''Policy must be a draft and submitter must differ from proposer''; END IF;',' IF NOT FOUND THEN RAISE EXCEPTION ''Policy must be a draft and submitter must differ from proposer''; END IF;
 INSERT INTO governance.doa_policy_events(policy_version_id,event_type,actor_user_id,reason) VALUES(p_policy_version_id,''SUBMITTED'',auth.uid(),''Submitted for independent Board decision'');');
 EXECUTE d;
 SELECT pg_get_functiondef('public.board_decide_doa_policy(uuid,text,text,text)'::regprocedure) INTO d;
 d:=replace(d,' approved_by=CASE WHEN p_decision=''APPROVE'' THEN auth.uid() ELSE NULL END,approved_at=CASE WHEN p_decision=''APPROVE'' THEN now() ELSE NULL END,',' decided_by=auth.uid(),decided_at=now(),approved_by=CASE WHEN p_decision=''APPROVE'' THEN auth.uid() ELSE NULL END,approved_at=CASE WHEN p_decision=''APPROVE'' THEN now() ELSE NULL END,');
 d:=replace(d,' IF NOT FOUND THEN RAISE EXCEPTION ''Board cannot decide own proposal or a policy that is not submitted''; END IF;',' IF NOT FOUND THEN RAISE EXCEPTION ''Board cannot decide own proposal or a policy that is not submitted''; END IF;
 INSERT INTO governance.doa_policy_events(policy_version_id,event_type,actor_user_id,reason,event_detail) VALUES(p_policy_version_id,CASE p_decision WHEN ''APPROVE'' THEN ''APPROVED'' ELSE ''REJECTED'' END,auth.uid(),btrim(p_reason),jsonb_build_object(''resolution_reference'',p_resolution_reference));');
 EXECUTE d;
 SELECT pg_get_functiondef('public.activate_doa_policy(uuid)'::regprocedure) INTO d;
 d:=replace(d,' UPDATE governance.doa_policy_versions SET policy_status=''ACTIVE'',effective_to=NULL WHERE policy_version_id=p_policy_version_id;',' UPDATE governance.doa_policy_versions SET policy_status=''ACTIVE'',effective_to=NULL WHERE policy_version_id=p_policy_version_id;
 INSERT INTO governance.doa_policy_events(policy_version_id,event_type,actor_user_id,reason) VALUES(p_policy_version_id,''ACTIVATED'',auth.uid(),''Board-approved policy version activated by a separate Board member'');');
 EXECUTE d;
END
$patch$;
COMMIT;