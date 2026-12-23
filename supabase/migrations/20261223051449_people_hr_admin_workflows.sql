
create or replace function public.save_employee_record(
 p_user_id uuid,p_employee_number text,p_department_id uuid,p_position_id uuid,p_manager_user_id uuid,
 p_employment_type text,p_employment_status text,p_hire_date date,p_probation_end_date date,p_contract_end_date date,p_work_location text
) returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_id uuid; v_before jsonb; v_after jsonb;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if exists(select 1 from hr.employee_records where user_id=p_user_id) then
  if not exists(select 1 from public.current_user_permissions(null::uuid) p where p.permission_code='hr.employees.update') then raise exception 'Permission denied' using errcode='42501'; end if;
 else
  if not exists(select 1 from public.current_user_permissions(null::uuid) p where p.permission_code='hr.employees.create') then raise exception 'Permission denied' using errcode='42501'; end if;
 end if;
 if p_user_id is null or p_department_id is null or p_position_id is null or btrim(coalesce(p_employee_number,''))='' then raise exception 'Employee number, employee, department and position are required'; end if;
 if p_manager_user_id=p_user_id then raise exception 'An employee cannot be their own manager'; end if;
 if not exists(select 1 from hr.positions where position_id=p_position_id and department_id=p_department_id and is_active) then raise exception 'Position must be active and belong to the selected department'; end if;
 select to_jsonb(e) into v_before from hr.employee_records e where e.user_id=p_user_id;
 insert into hr.employee_records(user_id,employee_number,department_id,position_id,manager_user_id,employment_type,employment_status,hire_date,probation_end_date,contract_end_date,work_location,created_by,updated_by)
 values(p_user_id,btrim(p_employee_number),p_department_id,p_position_id,p_manager_user_id,p_employment_type,p_employment_status,p_hire_date,p_probation_end_date,p_contract_end_date,nullif(btrim(p_work_location),''),auth.uid(),auth.uid())
 on conflict(user_id) do update set employee_number=excluded.employee_number,department_id=excluded.department_id,position_id=excluded.position_id,manager_user_id=excluded.manager_user_id,employment_type=excluded.employment_type,employment_status=excluded.employment_status,hire_date=excluded.hire_date,probation_end_date=excluded.probation_end_date,contract_end_date=excluded.contract_end_date,work_location=excluded.work_location,updated_by=auth.uid(),updated_at=now()
 returning employee_record_id into v_id;
 select to_jsonb(e) into v_after from hr.employee_records e where e.employee_record_id=v_id;
 insert into hr.employee_events(user_id,event_type,event_summary,before_state,after_state,actor_user_id)
 values(p_user_id,case when v_before is null then 'EMPLOYEE_CREATED' else 'EMPLOYEE_UPDATED' end,'Employee record created or updated',v_before,v_after,auth.uid());
 return v_id;
end;
$function$;

create or replace function public.manage_hr_department(p_department_id uuid,p_department_code text,p_department_name text,p_parent_department_id uuid,p_department_head_user_id uuid,p_is_active boolean)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_id uuid;
begin
 if auth.uid() is null or not exists(select 1 from public.current_user_permissions(null::uuid) p where p.permission_code in ('hr.employees.create','hr.employees.update')) then raise exception 'Permission denied' using errcode='42501'; end if;
 if btrim(coalesce(p_department_code,''))='' or btrim(coalesce(p_department_name,''))='' then raise exception 'Department code and name are required'; end if;
 if p_department_id is null then
  insert into hr.departments(department_code,department_name,parent_department_id,department_head_user_id,is_active) values(upper(btrim(p_department_code)),btrim(p_department_name),p_parent_department_id,p_department_head_user_id,coalesce(p_is_active,true)) returning department_id into v_id;
 else
  update hr.departments set department_code=upper(btrim(p_department_code)),department_name=btrim(p_department_name),parent_department_id=p_parent_department_id,department_head_user_id=p_department_head_user_id,is_active=coalesce(p_is_active,true),updated_at=now() where department_id=p_department_id returning department_id into v_id;
  if v_id is null then raise exception 'Department not found'; end if;
 end if;
 return v_id;
end;
$function$;

create or replace function public.manage_hr_position(p_position_id uuid,p_position_code text,p_position_title text,p_department_id uuid,p_reports_to_position_id uuid,p_job_grade text,p_position_description text,p_is_managerial boolean,p_is_active boolean)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_id uuid;
begin
 if auth.uid() is null or not exists(select 1 from public.current_user_permissions(null::uuid) p where p.permission_code in ('hr.employees.create','hr.employees.update')) then raise exception 'Permission denied' using errcode='42501'; end if;
 if btrim(coalesce(p_position_code,''))='' or btrim(coalesce(p_position_title,''))='' or p_department_id is null then raise exception 'Position code, title and department are required'; end if;
 if p_position_id is null then
  insert into hr.positions(position_code,position_title,department_id,reports_to_position_id,job_grade,position_description,is_managerial,is_active) values(upper(btrim(p_position_code)),btrim(p_position_title),p_department_id,p_reports_to_position_id,nullif(btrim(p_job_grade),''),nullif(btrim(p_position_description),''),coalesce(p_is_managerial,false),coalesce(p_is_active,true)) returning position_id into v_id;
 else
  update hr.positions set position_code=upper(btrim(p_position_code)),position_title=btrim(p_position_title),department_id=p_department_id,reports_to_position_id=p_reports_to_position_id,job_grade=nullif(btrim(p_job_grade),''),position_description=nullif(btrim(p_position_description),''),is_managerial=coalesce(p_is_managerial,false),is_active=coalesce(p_is_active,true),updated_at=now() where position_id=p_position_id returning position_id into v_id;
  if v_id is null then raise exception 'Position not found'; end if;
 end if;
 return v_id;
end;
$function$;

create or replace function public.assign_user_role(p_user_id uuid,p_role_id uuid,p_organisation_id uuid,p_effective_from timestamptz,p_effective_to timestamptz,p_reason text)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_id uuid; v_scope text; v_role_permissions text[]; v_actor_permissions text[];
begin
 if auth.uid() is null or not exists(select 1 from public.current_user_permissions(null::uuid) p where p.permission_code='identity.roles.assign') then raise exception 'Role assignment permission required' using errcode='42501'; end if;
 if p_user_id=auth.uid() then raise exception 'You cannot assign a role to yourself'; end if;
 select scope_type into v_scope from identity.roles where role_id=p_role_id and is_active;
 if v_scope is null then raise exception 'Active role not found'; end if;
 if (v_scope='SYSTEM' and p_organisation_id is not null) or (v_scope='ORGANISATION' and p_organisation_id is null) then raise exception 'Role scope does not match organisation selection'; end if;
 select coalesce(array_agg(pm.permission_code),'{}') into v_role_permissions from identity.role_permissions rp join identity.permissions pm on pm.permission_id=rp.permission_id where rp.role_id=p_role_id and pm.is_active;
 select coalesce(array_agg(p.permission_code),'{}') into v_actor_permissions from public.current_user_permissions(null::uuid) p;
 if exists(select 1 from unnest(v_role_permissions) x where not x=any(v_actor_permissions)) then raise exception 'You cannot assign permissions you do not hold'; end if;
 if exists(select 1 from identity.user_roles ur where ur.user_id=p_user_id and ur.role_id=p_role_id and ur.organisation_id is not distinct from p_organisation_id and ur.revoked_at is null and (ur.effective_to is null or ur.effective_to>now())) then raise exception 'This role is already actively assigned'; end if;
 insert into identity.user_roles(user_id,role_id,organisation_id,effective_from,effective_to,assigned_by,assignment_reason)
 values(p_user_id,p_role_id,p_organisation_id,coalesce(p_effective_from,now()),p_effective_to,auth.uid(),nullif(btrim(p_reason),'')) returning user_role_id into v_id;
 return v_id;
end;
$function$;

create or replace function public.revoke_user_role(p_user_role_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $function$
begin
 if auth.uid() is null or not exists(select 1 from public.current_user_permissions(null::uuid) p where p.permission_code='identity.roles.revoke') then raise exception 'Role revocation permission required' using errcode='42501'; end if;
 if btrim(coalesce(p_reason,''))='' then raise exception 'A revocation reason is required'; end if;
 update identity.user_roles set revoked_at=now(),revoked_by=auth.uid(),assignment_reason=concat_ws(' | ',assignment_reason,'REVOKED: '||btrim(p_reason)) where user_role_id=p_user_role_id and revoked_at is null;
 if not found then raise exception 'Active role assignment not found'; end if;
end;
$function$;

create or replace function public.provision_invited_profile(p_user_id uuid,p_display_name text,p_phone_number text)
returns void language plpgsql security definer set search_path=''
as $function$
begin
 if coalesce(auth.jwt()->>'role','')<>'service_role' then raise exception 'Service role required' using errcode='42501'; end if;
 if p_user_id is null or length(btrim(coalesce(p_display_name,'')))<2 then raise exception 'User ID and valid display name are required'; end if;
 insert into identity.profiles(user_id,display_name,phone_number,preferred_language,profile_status)
 values(p_user_id,btrim(p_display_name),nullif(btrim(p_phone_number),''),'en','ACTIVE')
 on conflict(user_id) do nothing;
end;
$function$;

revoke all on function public.save_employee_record(uuid,text,uuid,uuid,uuid,text,text,date,date,date,text) from public,anon;
revoke all on function public.manage_hr_department(uuid,text,text,uuid,uuid,boolean) from public,anon;
revoke all on function public.manage_hr_position(uuid,text,text,uuid,uuid,text,text,boolean,boolean) from public,anon;
revoke all on function public.assign_user_role(uuid,uuid,uuid,timestamptz,timestamptz,text) from public,anon;
revoke all on function public.revoke_user_role(uuid,text) from public,anon;
revoke all on function public.provision_invited_profile(uuid,text,text) from public,anon,authenticated;
grant execute on function public.save_employee_record(uuid,text,uuid,uuid,uuid,text,text,date,date,date,text) to authenticated;
grant execute on function public.manage_hr_department(uuid,text,text,uuid,uuid,boolean) to authenticated;
grant execute on function public.manage_hr_position(uuid,text,text,uuid,uuid,text,text,boolean,boolean) to authenticated;
grant execute on function public.assign_user_role(uuid,uuid,uuid,timestamptz,timestamptz,text) to authenticated;
grant execute on function public.revoke_user_role(uuid,text) to authenticated;
grant execute on function public.provision_invited_profile(uuid,text,text) to service_role;
