-- MAEL FOODS EMS
-- Organisation-scoped HR workspace, role administration and offboarding hardening.
-- This migration is prepared for isolated-database validation; do not apply to
-- production until the complete migration chain and authenticated tests pass.

BEGIN;

-- HR Managers may suspend or terminate employees as part of the controlled
-- offboarding workflow. Role assignment remains a separate Platform Admin duty.
INSERT INTO identity.role_permissions(role_id, permission_id)
SELECT r.role_id, p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON p.permission_code = 'identity.users.suspend'
WHERE r.role_code = 'HR_MANAGER'
ON CONFLICT DO NOTHING;

CREATE OR REPLACE FUNCTION public.list_people_workspace()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_result jsonb;
  v_organisation_id uuid;
  v_users boolean;
  v_roles boolean;
  v_hr boolean;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  SELECT o.organisation_id INTO v_organisation_id
  FROM org.organisations o
  WHERE o.organisation_code = 'MAEL-HQ'
  LIMIT 1;

  IF v_organisation_id IS NULL THEN
    RAISE EXCEPTION 'MAEL FOODS organisation is not configured' USING ERRCODE = '42501';
  END IF;

  v_users := identity.has_permission('identity.users.read', v_organisation_id);
  v_roles := identity.has_permission('identity.roles.read', v_organisation_id);
  v_hr := identity.has_permission('hr.employees.read', v_organisation_id)
       OR identity.has_permission('hr.employees.create', v_organisation_id)
       OR identity.has_permission('hr.employees.update', v_organisation_id);

  IF NOT v_users AND NOT v_roles AND NOT v_hr THEN
    RAISE EXCEPTION 'Permission denied' USING ERRCODE = '42501';
  END IF;

  SELECT jsonb_build_object(
    'organisation_id', v_organisation_id,
    'users', CASE WHEN v_users OR v_hr THEN
      COALESCE((
        SELECT jsonb_agg(
          jsonb_build_object(
            'user_id', p.user_id,
            'display_name', p.display_name,
            'phone_number', p.phone_number,
            'preferred_language', p.preferred_language,
            'profile_status', p.profile_status,
            'last_seen_at', p.last_seen_at,
            'created_at', p.created_at,
            'role_assignments', (
              SELECT COALESCE(jsonb_agg(
                jsonb_build_object(
                  'user_role_id', ur.user_role_id,
                  'role_code', r.role_code,
                  'role_name', r.role_name,
                  'organisation_id', ur.organisation_id,
                  'effective_from', ur.effective_from,
                  'effective_to', ur.effective_to,
                  'revoked_at', ur.revoked_at,
                  'assignment_reason', ur.assignment_reason
                ) ORDER BY r.role_name
              ), '[]'::jsonb)
              FROM identity.user_roles ur
              JOIN identity.roles r ON r.role_id = ur.role_id
              WHERE ur.user_id = p.user_id
                AND (
                  (r.scope_type = 'ORGANISATION' AND ur.organisation_id = v_organisation_id)
                  OR (r.scope_type = 'SYSTEM' AND ur.organisation_id IS NULL)
                )
            ),
            'employee', CASE WHEN v_hr THEN (
              SELECT to_jsonb(e) || jsonb_build_object(
                'department_name', d.department_name,
                'position_title', pos.position_title,
                'manager_name', mgr.display_name
              )
              FROM hr.employee_records e
              JOIN hr.departments d ON d.department_id = e.department_id
              JOIN hr.positions pos ON pos.position_id = e.position_id
              LEFT JOIN identity.profiles mgr ON mgr.user_id = e.manager_user_id
              WHERE e.user_id = p.user_id
            ) ELSE NULL END
          ) ORDER BY p.display_name
        )
        FROM identity.profiles p
        WHERE EXISTS (
          SELECT 1
          FROM org.organisation_memberships m
          WHERE m.organisation_id = v_organisation_id
            AND m.user_id = p.user_id
            AND m.membership_status = 'ACTIVE'
            AND m.revoked_at IS NULL
            AND m.effective_from <= now()
            AND (m.effective_to IS NULL OR m.effective_to > now())
        )
        OR (v_hr AND EXISTS (
          SELECT 1 FROM hr.employee_records e WHERE e.user_id = p.user_id
        ))
      ), '[]'::jsonb)
    ELSE '[]'::jsonb END,
    'roles', CASE WHEN v_roles THEN
      COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'role_id', r.role_id,
          'role_code', r.role_code,
          'role_name', r.role_name,
          'role_description', r.role_description,
          'scope_type', r.scope_type,
          'is_system_role', r.is_system_role,
          'is_active', r.is_active,
          'permission_codes', (
            SELECT COALESCE(jsonb_agg(pm.permission_code ORDER BY pm.permission_code), '[]'::jsonb)
            FROM identity.role_permissions rp
            JOIN identity.permissions pm ON pm.permission_id = rp.permission_id
            WHERE rp.role_id = r.role_id AND pm.is_active
          )
        ) ORDER BY r.role_name)
        FROM identity.roles r
      ), '[]'::jsonb)
    ELSE '[]'::jsonb END,
    'departments', CASE WHEN v_hr THEN
      COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'department_id', d.department_id,
          'department_code', d.department_code,
          'department_name', d.department_name,
          'parent_department_id', d.parent_department_id,
          'department_head_user_id', d.department_head_user_id,
          'is_active', d.is_active
        ) ORDER BY d.department_name)
        FROM hr.departments d
      ), '[]'::jsonb)
    ELSE '[]'::jsonb END,
    'positions', CASE WHEN v_hr THEN
      COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'position_id', p.position_id,
          'position_code', p.position_code,
          'position_title', p.position_title,
          'department_id', p.department_id,
          'reports_to_position_id', p.reports_to_position_id,
          'job_grade', p.job_grade,
          'position_description', p.position_description,
          'is_managerial', p.is_managerial,
          'is_active', p.is_active
        ) ORDER BY p.position_title)
        FROM hr.positions p
      ), '[]'::jsonb)
    ELSE '[]'::jsonb END
  ) INTO v_result;

  RETURN v_result;
END;
$function$;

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
SET search_path = ''
AS $function$
DECLARE
  v_id uuid;
  v_before jsonb;
  v_after jsonb;
  v_organisation_id uuid;
  v_exists boolean;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  SELECT o.organisation_id INTO v_organisation_id
  FROM org.organisations o WHERE o.organisation_code = 'MAEL-HQ' LIMIT 1;
  IF v_organisation_id IS NULL THEN
    RAISE EXCEPTION 'MAEL FOODS organisation is not configured' USING ERRCODE = '42501';
  END IF;

  SELECT EXISTS(SELECT 1 FROM hr.employee_records e WHERE e.user_id = p_user_id)
  INTO v_exists;

  IF v_exists THEN
    IF NOT identity.has_permission('hr.employees.update', v_organisation_id) THEN
      RAISE EXCEPTION 'Permission denied' USING ERRCODE = '42501';
    END IF;
  ELSE
    IF NOT identity.has_permission('hr.employees.create', v_organisation_id) THEN
      RAISE EXCEPTION 'Permission denied' USING ERRCODE = '42501';
    END IF;
  END IF;

  IF p_user_id IS NULL OR p_department_id IS NULL OR p_position_id IS NULL
     OR btrim(coalesce(p_employee_number, '')) = '' THEN
    RAISE EXCEPTION 'Employee number, employee, department and position are required';
  END IF;

  IF p_employment_status NOT IN ('ONBOARDING', 'ACTIVE', 'PROBATION', 'LEAVE') THEN
    RAISE EXCEPTION 'Suspension and termination must use the controlled offboarding workflow';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM org.organisation_memberships m
    JOIN identity.profiles p ON p.user_id = m.user_id
    WHERE m.organisation_id = v_organisation_id
      AND m.user_id = p_user_id
      AND m.membership_status = 'ACTIVE'
      AND m.revoked_at IS NULL
      AND m.effective_from <= now()
      AND (m.effective_to IS NULL OR m.effective_to > now())
      AND p.profile_status = 'ACTIVE'
  ) THEN
    RAISE EXCEPTION 'Employee must have an active MAEL FOODS staff membership';
  END IF;

  IF p_manager_user_id = p_user_id THEN
    RAISE EXCEPTION 'An employee cannot be their own manager';
  END IF;

  IF p_manager_user_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM hr.employee_records e
    WHERE e.user_id = p_manager_user_id
      AND e.employment_status IN ('ONBOARDING', 'ACTIVE', 'PROBATION', 'LEAVE')
  ) THEN
    RAISE EXCEPTION 'Selected manager must be a current employee';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM hr.positions
    WHERE position_id = p_position_id
      AND department_id = p_department_id
      AND is_active
  ) THEN
    RAISE EXCEPTION 'Position must be active and belong to the selected department';
  END IF;

  SELECT to_jsonb(e) INTO v_before
  FROM hr.employee_records e WHERE e.user_id = p_user_id;

  INSERT INTO hr.employee_records(
    user_id, employee_number, department_id, position_id, manager_user_id,
    employment_type, employment_status, hire_date, probation_end_date,
    contract_end_date, work_location, created_by, updated_by
  )
  VALUES (
    p_user_id, btrim(p_employee_number), p_department_id, p_position_id, p_manager_user_id,
    p_employment_type, p_employment_status, p_hire_date, p_probation_end_date,
    p_contract_end_date, nullif(btrim(p_work_location), ''), auth.uid(), auth.uid()
  )
  ON CONFLICT(user_id) DO UPDATE SET
    employee_number = excluded.employee_number,
    department_id = excluded.department_id,
    position_id = excluded.position_id,
    manager_user_id = excluded.manager_user_id,
    employment_type = excluded.employment_type,
    employment_status = excluded.employment_status,
    hire_date = excluded.hire_date,
    probation_end_date = excluded.probation_end_date,
    contract_end_date = excluded.contract_end_date,
    work_location = excluded.work_location,
    updated_by = auth.uid(),
    updated_at = now()
  RETURNING employee_record_id INTO v_id;

  SELECT to_jsonb(e) INTO v_after
  FROM hr.employee_records e WHERE e.employee_record_id = v_id;

  INSERT INTO hr.employee_events(user_id, event_type, event_summary, before_state, after_state, actor_user_id)
  VALUES (
    p_user_id,
    CASE WHEN v_before IS NULL THEN 'EMPLOYEE_CREATED' ELSE 'EMPLOYEE_UPDATED' END,
    'Employee record created or updated',
    v_before, v_after, auth.uid()
  );

  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.manage_hr_department(
  p_department_id uuid,
  p_department_code text,
  p_department_name text,
  p_parent_department_id uuid,
  p_department_head_user_id uuid,
  p_is_active boolean
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_id uuid;
  v_organisation_id uuid;
BEGIN
  SELECT o.organisation_id INTO v_organisation_id
  FROM org.organisations o WHERE o.organisation_code = 'MAEL-HQ' LIMIT 1;
  IF auth.uid() IS NULL OR v_organisation_id IS NULL
     OR NOT identity.has_permission('hr.employees.update', v_organisation_id) THEN
    RAISE EXCEPTION 'Permission denied' USING ERRCODE = '42501';
  END IF;
  IF btrim(coalesce(p_department_code, '')) = ''
     OR btrim(coalesce(p_department_name, '')) = '' THEN
    RAISE EXCEPTION 'Department code and name are required';
  END IF;
  IF p_department_head_user_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM org.organisation_memberships m
    WHERE m.organisation_id = v_organisation_id
      AND m.user_id = p_department_head_user_id
      AND m.membership_status = 'ACTIVE'
      AND m.revoked_at IS NULL
  ) THEN
    RAISE EXCEPTION 'Department head must be an active MAEL FOODS member';
  END IF;

  IF p_department_id IS NULL THEN
    INSERT INTO hr.departments(department_code, department_name, parent_department_id, department_head_user_id, is_active)
    VALUES (upper(btrim(p_department_code)), btrim(p_department_name), p_parent_department_id, p_department_head_user_id, coalesce(p_is_active, true))
    RETURNING department_id INTO v_id;
  ELSE
    UPDATE hr.departments
    SET department_code = upper(btrim(p_department_code)),
        department_name = btrim(p_department_name),
        parent_department_id = p_parent_department_id,
        department_head_user_id = p_department_head_user_id,
        is_active = coalesce(p_is_active, true),
        updated_at = now()
    WHERE department_id = p_department_id
    RETURNING department_id INTO v_id;
    IF v_id IS NULL THEN RAISE EXCEPTION 'Department not found'; END IF;
  END IF;
  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.manage_hr_position(
  p_position_id uuid,
  p_position_code text,
  p_position_title text,
  p_department_id uuid,
  p_reports_to_position_id uuid,
  p_job_grade text,
  p_position_description text,
  p_is_managerial boolean,
  p_is_active boolean
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_id uuid;
  v_organisation_id uuid;
BEGIN
  SELECT o.organisation_id INTO v_organisation_id
  FROM org.organisations o WHERE o.organisation_code = 'MAEL-HQ' LIMIT 1;
  IF auth.uid() IS NULL OR v_organisation_id IS NULL
     OR NOT identity.has_permission('hr.employees.update', v_organisation_id) THEN
    RAISE EXCEPTION 'Permission denied' USING ERRCODE = '42501';
  END IF;
  IF btrim(coalesce(p_position_code, '')) = ''
     OR btrim(coalesce(p_position_title, '')) = ''
     OR p_department_id IS NULL THEN
    RAISE EXCEPTION 'Position code, title and department are required';
  END IF;
  IF p_reports_to_position_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM hr.positions p
    WHERE p.position_id = p_reports_to_position_id
      AND p.department_id = p_department_id
      AND p.is_active
  ) THEN
    RAISE EXCEPTION 'Reporting position must be active in the same department';
  END IF;

  IF p_position_id IS NULL THEN
    INSERT INTO hr.positions(
      position_code, position_title, department_id, reports_to_position_id,
      job_grade, position_description, is_managerial, is_active
    )
    VALUES (
      upper(btrim(p_position_code)), btrim(p_position_title), p_department_id,
      p_reports_to_position_id, nullif(btrim(p_job_grade), ''),
      nullif(btrim(p_position_description), ''), coalesce(p_is_managerial, false),
      coalesce(p_is_active, true)
    )
    RETURNING position_id INTO v_id;
  ELSE
    UPDATE hr.positions
    SET position_code = upper(btrim(p_position_code)),
        position_title = btrim(p_position_title),
        department_id = p_department_id,
        reports_to_position_id = p_reports_to_position_id,
        job_grade = nullif(btrim(p_job_grade), ''),
        position_description = nullif(btrim(p_position_description), ''),
        is_managerial = coalesce(p_is_managerial, false),
        is_active = coalesce(p_is_active, true),
        updated_at = now()
    WHERE position_id = p_position_id
    RETURNING position_id INTO v_id;
    IF v_id IS NULL THEN RAISE EXCEPTION 'Position not found'; END IF;
  END IF;
  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.assign_user_role(
  p_user_id uuid,
  p_role_id uuid,
  p_organisation_id uuid,
  p_effective_from timestamptz,
  p_effective_to timestamptz,
  p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_id uuid;
  v_scope text;
  v_role_permissions text[];
  v_actor_permissions text[];
  v_check_organisation_id uuid;
  v_mael_organisation_id uuid;
BEGIN
  IF auth.uid() IS NULL OR p_user_id IS NULL OR p_role_id IS NULL THEN
    RAISE EXCEPTION 'Authentication and role target are required' USING ERRCODE = '42501';
  END IF;
  SELECT o.organisation_id INTO v_mael_organisation_id
  FROM org.organisations o WHERE o.organisation_code = 'MAEL-HQ' LIMIT 1;

  SELECT scope_type INTO v_scope
  FROM identity.roles WHERE role_id = p_role_id AND is_active;
  IF v_scope IS NULL THEN RAISE EXCEPTION 'Active role not found'; END IF;

  IF (v_scope = 'SYSTEM' AND p_organisation_id IS NOT NULL)
     OR (v_scope = 'ORGANISATION' AND (p_organisation_id IS NULL OR p_organisation_id <> v_mael_organisation_id)) THEN
    RAISE EXCEPTION 'Role scope does not match the MAEL FOODS organisation';
  END IF;

  v_check_organisation_id := CASE WHEN v_scope = 'SYSTEM' THEN NULL ELSE v_mael_organisation_id END;
  IF NOT identity.has_permission('identity.roles.assign', v_check_organisation_id) THEN
    RAISE EXCEPTION 'Role assignment permission required' USING ERRCODE = '42501';
  END IF;
  IF p_user_id = auth.uid() THEN RAISE EXCEPTION 'You cannot assign a role to yourself'; END IF;

  IF v_scope = 'ORGANISATION' AND NOT EXISTS (
    SELECT 1 FROM org.organisation_memberships m
    JOIN identity.profiles p ON p.user_id = m.user_id
    WHERE m.organisation_id = v_mael_organisation_id
      AND m.user_id = p_user_id
      AND m.membership_status = 'ACTIVE'
      AND m.revoked_at IS NULL
      AND m.effective_from <= now()
      AND (m.effective_to IS NULL OR m.effective_to > now())
      AND p.profile_status = 'ACTIVE'
  ) THEN
    RAISE EXCEPTION 'Role target must be an active MAEL FOODS member';
  END IF;

  SELECT COALESCE(array_agg(pm.permission_code), '{}')
  INTO v_role_permissions
  FROM identity.role_permissions rp
  JOIN identity.permissions pm ON pm.permission_id = rp.permission_id
  WHERE rp.role_id = p_role_id AND pm.is_active;

  SELECT COALESCE(array_agg(p.permission_code), '{}')
  INTO v_actor_permissions
  FROM identity.current_user_permissions(v_check_organisation_id) p;

  IF EXISTS (
    SELECT 1 FROM unnest(v_role_permissions) x
    WHERE NOT x = ANY(v_actor_permissions)
  ) THEN
    RAISE EXCEPTION 'You cannot assign permissions you do not hold';
  END IF;

  IF EXISTS (
    SELECT 1 FROM identity.user_roles ur
    WHERE ur.user_id = p_user_id
      AND ur.role_id = p_role_id
      AND ur.organisation_id IS NOT DISTINCT FROM p_organisation_id
      AND ur.revoked_at IS NULL
      AND ur.effective_from <= now()
      AND (ur.effective_to IS NULL OR ur.effective_to > now())
  ) THEN
    RAISE EXCEPTION 'This role is already actively assigned';
  END IF;

  INSERT INTO identity.user_roles(
    user_id, role_id, organisation_id, effective_from, effective_to, assigned_by, assignment_reason
  )
  VALUES (
    p_user_id, p_role_id, p_organisation_id, coalesce(p_effective_from, now()),
    p_effective_to, auth.uid(), nullif(btrim(p_reason), '')
  )
  RETURNING user_role_id INTO v_id;

  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.revoke_user_role(p_user_role_id uuid, p_reason text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_organisation_id uuid;
  v_scope text;
  v_mael_organisation_id uuid;
BEGIN
  IF auth.uid() IS NULL OR btrim(coalesce(p_reason, '')) = '' THEN
    RAISE EXCEPTION 'Authentication and a revocation reason are required' USING ERRCODE = '42501';
  END IF;

  SELECT o.organisation_id INTO v_mael_organisation_id
  FROM org.organisations o WHERE o.organisation_code = 'MAEL-HQ' LIMIT 1;

  SELECT ur.organisation_id, r.scope_type
  INTO v_organisation_id, v_scope
  FROM identity.user_roles ur
  JOIN identity.roles r ON r.role_id = ur.role_id
  WHERE ur.user_role_id = p_user_role_id
    AND ur.revoked_at IS NULL
  FOR UPDATE OF ur;

  IF NOT FOUND THEN RAISE EXCEPTION 'Active role assignment not found'; END IF;

  IF (v_scope = 'SYSTEM' AND v_organisation_id IS NOT NULL)
     OR (v_scope = 'ORGANISATION' AND v_organisation_id <> v_mael_organisation_id) THEN
    RAISE EXCEPTION 'Role assignment is outside MAEL FOODS scope' USING ERRCODE = '42501';
  END IF;

  IF NOT identity.has_permission(
    'identity.roles.revoke',
    CASE WHEN v_scope = 'SYSTEM' THEN NULL ELSE v_mael_organisation_id END
  ) THEN
    RAISE EXCEPTION 'Role revocation permission required' USING ERRCODE = '42501';
  END IF;

  UPDATE identity.user_roles
  SET revoked_at = now(),
      revoked_by = auth.uid(),
      assignment_reason = concat_ws(' | ', assignment_reason, 'REVOKED: ' || btrim(p_reason))
  WHERE user_role_id = p_user_role_id AND revoked_at IS NULL;

  IF NOT FOUND THEN RAISE EXCEPTION 'Active role assignment not found'; END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.manage_employee_offboarding(
  p_user_id uuid,
  p_action text,
  p_reason text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_before jsonb;
  v_after jsonb;
  v_employee_status text;
  v_event_type text;
  v_summary text;
  v_organisation_id uuid;
  v_membership_status text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;
  IF p_user_id IS NULL OR p_user_id = auth.uid() THEN
    RAISE EXCEPTION 'You cannot offboard your own account' USING ERRCODE = '42501';
  END IF;

  SELECT o.organisation_id INTO v_organisation_id
  FROM org.organisations o WHERE o.organisation_code = 'MAEL-HQ' LIMIT 1;
  IF v_organisation_id IS NULL
     OR NOT identity.has_permission('hr.employees.update', v_organisation_id)
     OR NOT identity.has_permission('identity.users.suspend', v_organisation_id) THEN
    RAISE EXCEPTION 'Employee offboarding permission required' USING ERRCODE = '42501';
  END IF;

  IF length(btrim(coalesce(p_reason, ''))) < 5 OR length(btrim(p_reason)) > 1000 THEN
    RAISE EXCEPTION 'Provide an explanation between 5 and 1000 characters';
  END IF;
  IF upper(coalesce(p_action, '')) NOT IN ('SUSPEND', 'TERMINATE', 'REACTIVATE') THEN
    RAISE EXCEPTION 'Unsupported employee offboarding action';
  END IF;

  SELECT m.membership_status INTO v_membership_status
  FROM org.organisation_memberships m
  WHERE m.organisation_id = v_organisation_id AND m.user_id = p_user_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Employee is not a MAEL FOODS organisation member'; END IF;

  SELECT jsonb_build_object(
    'employee', to_jsonb(e),
    'profile_status', p.profile_status,
    'staff_access_status', sp.staff_access_status,
    'membership_status', v_membership_status
  ), e.employment_status
  INTO v_before, v_employee_status
  FROM hr.employee_records e
  JOIN identity.profiles p ON p.user_id = e.user_id
  LEFT JOIN identity.staff_profiles sp ON sp.user_id = e.user_id
  WHERE e.user_id = p_user_id
  FOR UPDATE OF e, p;

  IF NOT FOUND THEN RAISE EXCEPTION 'Employee record not found'; END IF;

  IF upper(p_action) = 'SUSPEND' THEN
    IF v_employee_status = 'EXITED' THEN
      RAISE EXCEPTION 'Terminated employees cannot be suspended';
    END IF;
    UPDATE hr.employee_records
    SET employment_status = 'SUSPENDED', updated_by = auth.uid(), updated_at = now()
    WHERE user_id = p_user_id;
    UPDATE identity.profiles
    SET profile_status = 'SUSPENDED', updated_at = now()
    WHERE user_id = p_user_id;
    UPDATE identity.staff_profiles
    SET staff_access_status = 'SUSPENDED', updated_at = now()
    WHERE user_id = p_user_id;
    UPDATE org.organisation_memberships
    SET membership_status = 'SUSPENDED'
    WHERE organisation_id = v_organisation_id AND user_id = p_user_id
      AND membership_status = 'ACTIVE';
    v_event_type := 'EMPLOYEE_ACCESS_SUSPENDED';
    v_summary := 'Employee access suspended: ' || btrim(p_reason);

  ELSIF upper(p_action) = 'REACTIVATE' THEN
    IF v_employee_status = 'EXITED' THEN
      RAISE EXCEPTION 'Terminated employment cannot be reactivated from this workflow';
    END IF;
    IF v_membership_status = 'REVOKED' THEN
      RAISE EXCEPTION 'Revoked organisation membership requires a separately approved rehire';
    END IF;
    UPDATE hr.employee_records
    SET employment_status = 'ACTIVE', updated_by = auth.uid(), updated_at = now()
    WHERE user_id = p_user_id;
    UPDATE identity.profiles
    SET profile_status = 'ACTIVE', updated_at = now()
    WHERE user_id = p_user_id;
    UPDATE identity.staff_profiles
    SET staff_access_status = 'ACTIVE', updated_at = now()
    WHERE user_id = p_user_id;
    UPDATE org.organisation_memberships
    SET membership_status = 'ACTIVE'
    WHERE organisation_id = v_organisation_id AND user_id = p_user_id
      AND membership_status = 'SUSPENDED';
    v_event_type := 'EMPLOYEE_ACCESS_RESTORED';
    v_summary := 'Employee access restored: ' || btrim(p_reason);

  ELSE
    IF v_employee_status = 'EXITED' OR v_membership_status = 'REVOKED' THEN
      RAISE EXCEPTION 'Employment or organisation membership is already terminated';
    END IF;
    UPDATE hr.employee_records
    SET employment_status = 'EXITED', updated_by = auth.uid(), updated_at = now()
    WHERE user_id = p_user_id;
    UPDATE identity.profiles
    SET profile_status = 'DEACTIVATED', updated_at = now()
    WHERE user_id = p_user_id;
    UPDATE identity.staff_profiles
    SET staff_access_status = 'REVOKED', updated_at = now()
    WHERE user_id = p_user_id;
    UPDATE identity.user_roles
    SET revoked_at = now(),
        revoked_by = auth.uid(),
        assignment_reason = concat_ws(' | ', assignment_reason, 'EMPLOYMENT TERMINATED: ' || btrim(p_reason))
    WHERE user_id = p_user_id AND revoked_at IS NULL;
    UPDATE org.organisation_memberships
    SET membership_status = 'REVOKED',
        revoked_at = now(),
        revoked_by = auth.uid(),
        revocation_reason = btrim(p_reason)
    WHERE organisation_id = v_organisation_id AND user_id = p_user_id
      AND membership_status <> 'REVOKED';
    v_event_type := 'EMPLOYMENT_TERMINATED';
    v_summary := 'Employment terminated and access revoked: ' || btrim(p_reason);
  END IF;

  DELETE FROM auth.sessions WHERE user_id = p_user_id;

  SELECT jsonb_build_object(
    'employee', to_jsonb(e),
    'profile_status', p.profile_status,
    'staff_access_status', sp.staff_access_status,
    'membership_status', m.membership_status
  )
  INTO v_after
  FROM hr.employee_records e
  JOIN identity.profiles p ON p.user_id = e.user_id
  LEFT JOIN identity.staff_profiles sp ON sp.user_id = e.user_id
  LEFT JOIN org.organisation_memberships m
    ON m.user_id = e.user_id AND m.organisation_id = v_organisation_id
  WHERE e.user_id = p_user_id;

  INSERT INTO hr.employee_events(user_id, event_type, event_summary, before_state, after_state, actor_user_id)
  VALUES (p_user_id, v_event_type, v_summary, v_before, v_after, auth.uid());
END;
$function$;

REVOKE ALL ON FUNCTION public.list_people_workspace() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.save_employee_record(uuid,text,uuid,uuid,uuid,text,text,date,date,date,text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.manage_hr_department(uuid,text,text,uuid,uuid,boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.manage_hr_position(uuid,text,text,uuid,uuid,text,text,boolean,boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.assign_user_role(uuid,uuid,uuid,timestamptz,timestamptz,text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.revoke_user_role(uuid,text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.manage_employee_offboarding(uuid,text,text) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.list_people_workspace() TO authenticated;
GRANT EXECUTE ON FUNCTION public.save_employee_record(uuid,text,uuid,uuid,uuid,text,text,date,date,date,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.manage_hr_department(uuid,text,text,uuid,uuid,boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.manage_hr_position(uuid,text,text,uuid,uuid,text,text,boolean,boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.assign_user_role(uuid,uuid,uuid,timestamptz,timestamptz,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.revoke_user_role(uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.manage_employee_offboarding(uuid,text,text) TO authenticated;

COMMIT;
