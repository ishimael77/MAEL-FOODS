-- Add active role references to governance workspace for threshold and risk assignment.
DO $migration$
DECLARE v_definition text;
BEGIN
 SELECT pg_get_functiondef('public.list_governance_workspace()'::regprocedure) INTO v_definition;
 v_definition:=replace(v_definition,'''risks'',CASE WHEN v_risk_read THEN','''roles'',COALESCE((SELECT jsonb_agg(jsonb_build_object(''role_code'',r.role_code,''role_name'',r.role_name) ORDER BY r.role_name) FROM identity.roles r WHERE r.is_active),''[]''::jsonb),
 ''risks'',CASE WHEN v_risk_read THEN');
 EXECUTE v_definition;
END
$migration$;