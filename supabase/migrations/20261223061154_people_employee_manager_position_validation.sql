CREATE OR REPLACE FUNCTION public.save_employee_record(
 p_user_id uuid,
 p_employee_number text,
 p_department_id uuid,
 p_position_id uuid,
 p_manager_user_id uuid,
 p_employment_type text,
 p_employment_status text,
 p_hire_date date,
 p_probation_end_date date,
 p_contract_end_date date,
 p_work_location text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
 v_id uuid;
 v_before jsonb;
 v_after jsonb;
 v_reports_to_position_id uuid;
 v_manager_position_id uuid;
 v_manager_status text;
 v_cycle boolean := false;
BEGIN
 IF auth.uid() IS NULL THEN
  RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501';
 END IF;

 IF EXISTS (SELECT 1 FROM hr.employee_records WHERE user_id=p_user_id) THEN
  IF NOT EXISTS (SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='hr.employees.update') THEN
   RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501';
  END IF;
 ELSE
  IF NOT EXISTS (SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='hr.employees.create') THEN
   RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501';
  END IF;
 END IF;

 IF p_user_id IS NULL OR p_department_id IS NULL OR p_position_id IS NULL OR btrim(coalesce(p_employee_number,''))='' THEN
  RAISE EXCEPTION 'Employee number, employee, department and position are required';
 END IF;
 IF p_manager_user_id=p_user_id THEN
  RAISE EXCEPTION 'An employee cannot be their own manager';
 END IF;

 SELECT pos.reports_to_position_id
 INTO v_reports_to_position_id
 FROM hr.positions pos
 WHERE pos.position_id=p_position_id
   AND pos.department_id=p_department_id
   AND pos.is_active;

 IF NOT FOUND THEN
  RAISE EXCEPTION 'Position must be active and belong to the selected department';
 END IF;

 IF p_manager_user_id IS NOT NULL THEN
  IF v_reports_to_position_id IS NULL THEN
   RAISE EXCEPTION 'This position has no reporting position and cannot be assigned a line manager';
  END IF;

  SELECT e.position_id, e.employment_status
  INTO v_manager_position_id, v_manager_status
  FROM hr.employee_records e
  JOIN hr.positions manager_position ON manager_position.position_id=e.position_id
  WHERE e.user_id=p_manager_user_id
    AND manager_position.is_active;

  IF NOT FOUND THEN
   RAISE EXCEPTION 'Selected manager must have an active employee record and active position';
  END IF;

  IF v_manager_position_id IS DISTINCT FROM v_reports_to_position_id THEN
   RAISE EXCEPTION 'Selected manager must occupy the reporting position defined for this role';
  END IF;

  IF upper(coalesce(v_manager_status,'')) IN ('EXITED','SUSPENDED') THEN
   RAISE EXCEPTION 'Selected manager is not eligible to supervise employees';
  END IF;

  WITH RECURSIVE manager_chain(user_id, manager_user_id, path, cycle) AS (
   SELECT e.user_id, e.manager_user_id, ARRAY[e.user_id]::uuid[], false
   FROM hr.employee_records e
   WHERE e.user_id=p_manager_user_id
   UNION ALL
   SELECT e.user_id, e.manager_user_id, mc.path || e.user_id, e.user_id=ANY(mc.path)
   FROM hr.employee_records e
   JOIN manager_chain mc ON e.user_id=mc.manager_user_id
   WHERE mc.manager_user_id IS NOT NULL AND NOT mc.cycle
  )
  SELECT EXISTS (
   SELECT 1 FROM manager_chain
   WHERE user_id=p_user_id OR cycle
  ) INTO v_cycle;

  IF v_cycle THEN
   RAISE EXCEPTION 'This reporting assignment would create a management cycle';
  END IF;
 END IF;

 SELECT to_jsonb(e) INTO v_before
 FROM hr.employee_records e
 WHERE e.user_id=p_user_id;

 INSERT INTO hr.employee_records(
  user_id, employee_number, department_id, position_id, manager_user_id,
  employment_type, employment_status, hire_date, probation_end_date,
  contract_end_date, work_location, created_by, updated_by
 )
 VALUES (
  p_user_id, btrim(p_employee_number), p_department_id, p_position_id, p_manager_user_id,
  p_employment_type, p_employment_status, p_hire_date, p_probation_end_date,
  p_contract_end_date, nullif(btrim(p_work_location),''), auth.uid(), auth.uid()
 )
 ON CONFLICT(user_id) DO UPDATE SET
  employee_number=excluded.employee_number,
  department_id=excluded.department_id,
  position_id=excluded.position_id,
  manager_user_id=excluded.manager_user_id,
  employment_type=excluded.employment_type,
  employment_status=excluded.employment_status,
  hire_date=excluded.hire_date,
  probation_end_date=excluded.probation_end_date,
  contract_end_date=excluded.contract_end_date,
  work_location=excluded.work_location,
  updated_by=auth.uid(),
  updated_at=now()
 RETURNING employee_record_id INTO v_id;

 SELECT to_jsonb(e) INTO v_after
 FROM hr.employee_records e
 WHERE e.employee_record_id=v_id;

 INSERT INTO hr.employee_events(
  user_id, event_type, event_summary, before_state, after_state, actor_user_id
 )
 VALUES (
  p_user_id,
  CASE WHEN v_before IS NULL THEN 'EMPLOYEE_CREATED' ELSE 'EMPLOYEE_UPDATED' END,
  'Employee record created or updated',
  v_before, v_after, auth.uid()
 );

 RETURN v_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.save_employee_record(uuid,text,uuid,uuid,uuid,text,text,date,date,date,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_employee_record(uuid,text,uuid,uuid,uuid,text,text,date,date,date,text) TO authenticated;
