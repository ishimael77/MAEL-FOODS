-- Stage 1: Resolve the authenticated user's dashboard tier and department.
-- This function returns identity context only; it does not grant access to operational records.
create or replace function public.get_my_dashboard_context()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_roles text[];
  v_tier text;
  v_department_id uuid;
  v_department_name text;
  v_role_label text;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  select coalesce(array_agg(distinct p.role_code::text order by p.role_code::text), array[]::text[])
    into v_roles
  from public.current_user_permissions(null::uuid) p;

  if 'PLATFORM_ADMIN' = any(v_roles) then
    v_tier := 'PLATFORM_ADMIN';
    v_role_label := 'Platform Administration';
  elsif 'BOARD_MEMBER' = any(v_roles) then
    v_tier := 'BOARD';
    v_role_label := 'Board Oversight';
  elsif 'MANAGING_DIRECTOR' = any(v_roles) then
    v_tier := 'EXECUTIVE';
    v_role_label := 'Executive Management';
  elsif 'INTERNAL_AUDITOR' = any(v_roles) then
    v_tier := 'AUDIT';
    v_role_label := 'Internal Audit';
  elsif v_roles && array[
    'FINANCE_MANAGER','HR_MANAGER','LOGISTICS_MANAGER','OPERATIONS_MANAGER',
    'PROCUREMENT_MANAGER','SALES_MANAGER','WAREHOUSE_MANAGER'
  ]::text[] then
    v_tier := 'DEPARTMENT';
    v_role_label := 'Department Management';
  elsif cardinality(v_roles) > 0 then
    v_tier := 'OFFICER';
    v_role_label := 'Operational Workspace';
  else
    v_tier := 'NO_ROLE';
    v_role_label := 'No active staff role';
  end if;

  select e.department_id, d.department_name
    into v_department_id, v_department_name
  from hr.employee_records e
  join hr.departments d on d.department_id = e.department_id and d.is_active
  where e.user_id = auth.uid()
    and e.employment_status in ('ACTIVE','PROBATION')
  limit 1;

  if v_department_id is null then
    select d.department_id, d.department_name
      into v_department_id, v_department_name
    from hr.departments d
    where d.is_active and d.department_head_user_id = auth.uid()
    order by d.department_name
    limit 1;
  end if;

  return jsonb_build_object(
    'tier', v_tier,
    'role_label', v_role_label,
    'role_codes', to_jsonb(v_roles),
    'department_id', v_department_id,
    'department_name', v_department_name,
    'department_assigned', v_department_id is not null
  );
end;
$function$;

revoke all on function public.get_my_dashboard_context() from public, anon;
grant execute on function public.get_my_dashboard_context() to authenticated;
