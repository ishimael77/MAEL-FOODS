
create schema if not exists hr;
create table if not exists hr.departments (
 department_id uuid primary key default gen_random_uuid(),
 department_code varchar(40) not null unique check (btrim(department_code)<>''),
 department_name varchar(120) not null check (btrim(department_name)<>''),
 parent_department_id uuid references hr.departments(department_id),
 department_head_user_id uuid references identity.profiles(user_id),
 is_active boolean not null default true,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
create table if not exists hr.positions (
 position_id uuid primary key default gen_random_uuid(),
 position_code varchar(60) not null unique check (btrim(position_code)<>''),
 position_title varchar(140) not null check (btrim(position_title)<>''),
 department_id uuid not null references hr.departments(department_id),
 reports_to_position_id uuid references hr.positions(position_id),
 job_grade varchar(40),
 position_description text,
 is_managerial boolean not null default false,
 is_active boolean not null default true,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
create table if not exists hr.employee_records (
 employee_record_id uuid primary key default gen_random_uuid(),
 user_id uuid not null unique references identity.profiles(user_id),
 employee_number varchar(40) not null unique check (btrim(employee_number)<>''),
 department_id uuid not null references hr.departments(department_id),
 position_id uuid not null references hr.positions(position_id),
 manager_user_id uuid references identity.profiles(user_id),
 employment_type varchar(30) not null default 'FULL_TIME' check (employment_type in ('FULL_TIME','PART_TIME','FIXED_TERM','CASUAL','INTERN','CONSULTANT')),
 employment_status varchar(30) not null default 'ONBOARDING' check (employment_status in ('ONBOARDING','ACTIVE','PROBATION','LEAVE','SUSPENDED','EXITED')),
 hire_date date,
 probation_end_date date,
 contract_end_date date,
 work_location text,
 emergency_contact_name text,
 emergency_contact_phone text,
 created_by uuid references identity.profiles(user_id),
 updated_by uuid references identity.profiles(user_id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check (contract_end_date is null or hire_date is null or contract_end_date>=hire_date),
 check (probation_end_date is null or hire_date is null or probation_end_date>=hire_date)
);
create table if not exists hr.employee_events (
 employee_event_id uuid primary key default gen_random_uuid(),
 user_id uuid not null references identity.profiles(user_id),
 event_type varchar(40) not null,
 event_summary text not null,
 before_state jsonb,
 after_state jsonb,
 actor_user_id uuid not null references identity.profiles(user_id),
 created_at timestamptz not null default now()
);
create index if not exists employee_records_department_idx on hr.employee_records(department_id);
create index if not exists employee_records_manager_idx on hr.employee_records(manager_user_id);
create index if not exists employee_events_user_created_idx on hr.employee_events(user_id,created_at desc);
alter table hr.departments enable row level security;
alter table hr.positions enable row level security;
alter table hr.employee_records enable row level security;
alter table hr.employee_events enable row level security;
revoke all on schema hr from public, anon, authenticated;
revoke all on all tables in schema hr from public, anon, authenticated;

create or replace function public.list_people_workspace()
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_result jsonb; v_users boolean; v_roles boolean; v_hr boolean;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 v_users:=exists(select 1 from public.current_user_permissions(null::uuid) p where p.permission_code='identity.users.read');
 v_roles:=exists(select 1 from public.current_user_permissions(null::uuid) p where p.permission_code='identity.roles.read');
 v_hr:=exists(select 1 from public.current_user_permissions(null::uuid) p where p.permission_code in ('hr.employees.read','hr.employees.create','hr.employees.update'));
 if not v_users and not v_roles and not v_hr then raise exception 'Permission denied' using errcode='42501'; end if;
 select jsonb_build_object(
 'users',case when v_users or v_hr then coalesce((select jsonb_agg(jsonb_build_object(
  'user_id',p.user_id,'display_name',p.display_name,'phone_number',p.phone_number,'preferred_language',p.preferred_language,'profile_status',p.profile_status,'last_seen_at',p.last_seen_at,'created_at',p.created_at,
  'role_assignments',(select coalesce(jsonb_agg(jsonb_build_object('user_role_id',ur.user_role_id,'role_code',r.role_code,'role_name',r.role_name,'organisation_id',ur.organisation_id,'effective_from',ur.effective_from,'effective_to',ur.effective_to,'revoked_at',ur.revoked_at,'assignment_reason',ur.assignment_reason) order by r.role_name),'[]'::jsonb) from identity.user_roles ur join identity.roles r on r.role_id=ur.role_id where ur.user_id=p.user_id),
  'employee',(select to_jsonb(e) || jsonb_build_object('department_name',d.department_name,'position_title',pos.position_title,'manager_name',mgr.display_name) from hr.employee_records e join hr.departments d on d.department_id=e.department_id join hr.positions pos on pos.position_id=e.position_id left join identity.profiles mgr on mgr.user_id=e.manager_user_id where e.user_id=p.user_id)
 ) order by p.display_name) from identity.profiles p),'[]'::jsonb) else '[]'::jsonb end,
 'roles',case when v_roles then coalesce((select jsonb_agg(jsonb_build_object('role_id',r.role_id,'role_code',r.role_code,'role_name',r.role_name,'role_description',r.role_description,'scope_type',r.scope_type,'is_system_role',r.is_system_role,'is_active',r.is_active,'permission_codes',(select coalesce(jsonb_agg(pm.permission_code order by pm.permission_code),'[]'::jsonb) from identity.role_permissions rp join identity.permissions pm on pm.permission_id=rp.permission_id where rp.role_id=r.role_id and pm.is_active)) order by r.role_name) from identity.roles r),'[]'::jsonb) else '[]'::jsonb end,
 'departments',case when v_hr then coalesce((select jsonb_agg(jsonb_build_object('department_id',d.department_id,'department_code',d.department_code,'department_name',d.department_name,'parent_department_id',d.parent_department_id,'department_head_user_id',d.department_head_user_id,'is_active',d.is_active) order by d.department_name) from hr.departments d),'[]'::jsonb) else '[]'::jsonb end,
 'positions',case when v_hr then coalesce((select jsonb_agg(jsonb_build_object('position_id',p.position_id,'position_code',p.position_code,'position_title',p.position_title,'department_id',p.department_id,'reports_to_position_id',p.reports_to_position_id,'job_grade',p.job_grade,'position_description',p.position_description,'is_managerial',p.is_managerial,'is_active',p.is_active) order by p.position_title) from hr.positions p),'[]'::jsonb) else '[]'::jsonb end
 ) into v_result;
 return v_result;
end;
$function$;

create or replace function public.save_employee_record(
 p_user_id uuid,p_employee_number text,p_department_id uuid,p_position_id uuid,p_manager_user_id uuid,
 p_employment_type text,p_employment_status text,p_hire_date date,p_probation_end_date date,p_contract_end_date date,p_work_location text
) returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_id uuid; v_before jsonb; v_after jsonb; v_perm text;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 v_perm:=case when exists(select 1 from public.current_user_permissions(null::uuid) p where p.permission_code='hr.employees.create') then 'hr.employees.create' else 'hr.employees.update' end;
 if not exists(select 1 from public.current_user_permissions(null::uuid) p where p.permission_code=v_perm) then raise exception 'Permission denied' using errcode='42501'; end if;
 if p_user_id is null or p_department_id is null or p_position_id is null then raise exception 'Employee, department and position are required'; end if;
 if p_manager_user_id= p_user_id then raise exception 'An employee cannot be their own manager'; end if;
 if not exists(select 1 from hr.positions where position_id=p_position_id and department_id=p_department_id and is_active) then raise exception 'Position must be active and belong to the selected department'; end if;
 select to_jsonb(e) into v_before from hr.employee_records e where e.user_id=p_user_id;
 insert into hr.employee_records(user_id,employee_number,department_id,position_id,manager_user_id,employment_type,employment_status,hire_date,probation_end_date,contract_end_date,work_location,created_by,updated_by)
 values(p_user_id,btrim(p_employee_number),p_department_id,p_position_id,p_manager_user_id,p_employment_type,p_employment_status,p_hire_date,p_probation_end_date,p_contract_end_date,nullif(btrim(p_work_location),''),auth.uid(),auth.uid())
 on conflict(user_id) do update set employee_number=excluded.employee_number,department_id=excluded.department_id,position_id=excluded.position_id,manager_user_id=excluded.manager_user_id,employment_type=excluded.employment_type,employment_status=excluded.employment_status,hire_date=excluded.hire_date,probation_end_date=excluded.probation_end_date,contract_end_date=excluded.contract_end_date,work_location=excluded.work_location,updated_by=auth.uid(),updated_at=now()
 returning employee_record_id,to_jsonb(hr.employee_records.*) into v_id,v_after;
 insert into hr.employee_events(user_id,event_type,event_summary,before_state,after_state,actor_user_id)
 values(p_user_id,case when v_before is null then 'EMPLOYEE_CREATED' else 'EMPLOYEE_UPDATED' end,'Employee record created or updated',v_before,v_after,auth.uid());
 return v_id;
end;
$function$;

create or replace function public.update_my_staff_profile(p_display_name text,p_phone_number text,p_preferred_language text)
returns void language plpgsql security definer set search_path=''
as $function$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if length(btrim(coalesce(p_display_name,'')))<2 then raise exception 'Enter a valid display name'; end if;
 if p_preferred_language not in ('en','sw') then raise exception 'Unsupported language'; end if;
 update identity.profiles set display_name=btrim(p_display_name),phone_number=nullif(btrim(p_phone_number),''),preferred_language=p_preferred_language,updated_at=now() where user_id=auth.uid();
 if not found then raise exception 'Profile not found'; end if;
end;
$function$;

revoke all on function public.list_people_workspace() from public,anon;
revoke all on function public.save_employee_record(uuid,text,uuid,uuid,uuid,text,text,date,date,date,text) from public,anon;
revoke all on function public.update_my_staff_profile(text,text,text) from public,anon;
grant execute on function public.list_people_workspace() to authenticated;
grant execute on function public.save_employee_record(uuid,text,uuid,uuid,uuid,text,text,date,date,date,text) to authenticated;
grant execute on function public.update_my_staff_profile(text,text,text) to authenticated;
