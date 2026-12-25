-- Expose approval decision history to governance approval readers.
DO $patch$
DECLARE d text;
BEGIN
 SELECT pg_get_functiondef('public.list_governance_workspace()'::regprocedure) INTO d;
 d:=replace(d,'''risks'',CASE WHEN v_risk_read THEN','''approval_events'',CASE WHEN v_approval_read THEN COALESCE((SELECT jsonb_agg(jsonb_build_object(''approval_event_id'',e.approval_event_id,''approval_request_id'',e.approval_request_id,''step_number'',e.step_number,''decision'',e.decision,''reason'',e.reason,''actor_user_id'',e.actor_user_id,''created_at'',e.created_at) ORDER BY e.created_at DESC) FROM governance.approval_events e),''[]''::jsonb) ELSE ''[]''::jsonb END,
 ''risks'',CASE WHEN v_risk_read THEN');
 EXECUTE d;
END
$patch$;