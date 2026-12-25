-- Expose Board policy lifecycle audit history to governance readers only.
DO $patch$
DECLARE d text;
BEGIN
 SELECT pg_get_functiondef('public.list_governance_workspace()'::regprocedure) INTO d;
 d:=replace(d,'''thresholds'',CASE WHEN v_policy_read THEN','''policy_events'',CASE WHEN v_policy_read THEN COALESCE((SELECT jsonb_agg(jsonb_build_object(''policy_version_id'',e.policy_version_id,''event_type'',e.event_type,''actor_user_id'',e.actor_user_id,''reason'',e.reason,''event_detail'',e.event_detail,''created_at'',e.created_at) ORDER BY e.created_at DESC) FROM governance.doa_policy_events e),''[]''::jsonb) ELSE ''[]''::jsonb END,
 ''thresholds'',CASE WHEN v_policy_read THEN');
 EXECUTE d;
END
$patch$;