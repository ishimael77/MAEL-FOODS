
insert into identity.role_permissions(role_id,permission_id)
select r.role_id,p.permission_id
from identity.roles r cross join identity.permissions p
where r.role_code='PLATFORM_ADMIN'
  and p.permission_code in ('hr.employees.read','hr.employees.create','hr.employees.update')
  and p.is_active
on conflict do nothing;

create or replace function public.assign_user_role(p_user_id uuid,p_role_id uuid,p_organisation_id uuid,p_effective_from timestamptz,p_effective_to timestamptz,p_reason text)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_id uuid; v_scope text; v_role_permissions text[]; v_actor_permissions text[]; v_platform_admin boolean;
begin
 if auth.uid() is null or not exists(select 1 from public.current_user_permissions(null::uuid) p where p.permission_code='identity.roles.assign') then raise exception 'Role assignment permission required' using errcode='42501'; end if;
 if p_user_id=auth.uid() then raise exception 'You cannot assign a role to yourself'; end if;
 select scope_type into v_scope from identity.roles where role_id=p_role_id and is_active;
 if v_scope is null then raise exception 'Active role not found'; end if;
 if (v_scope='SYSTEM' and p_organisation_id is not null) or (v_scope='ORGANISATION' and p_organisation_id is null) then raise exception 'Role scope does not match organisation selection'; end if;
 select coalesce(array_agg(pm.permission_code),'{}') into v_role_permissions from identity.role_permissions rp join identity.permissions pm on pm.permission_id=rp.permission_id where rp.role_id=p_role_id and pm.is_active;
 select coalesce(array_agg(p.permission_code),'{}') into v_actor_permissions from public.current_user_permissions(null::uuid) p;
 v_platform_admin:= 'platform.settings.manage'=any(v_actor_permissions);
 if not v_platform_admin and exists(select 1 from unnest(v_role_permissions) x where not x=any(v_actor_permissions)) then raise exception 'You cannot assign permissions you do not hold'; end if;
 if exists(select 1 from identity.user_roles ur where ur.user_id=p_user_id and ur.role_id=p_role_id and ur.organisation_id is not distinct from p_organisation_id and ur.revoked_at is null and (ur.effective_to is null or ur.effective_to>now())) then raise exception 'This role is already actively assigned'; end if;
 insert into identity.user_roles(user_id,role_id,organisation_id,effective_from,effective_to,assigned_by,assignment_reason)
 values(p_user_id,p_role_id,p_organisation_id,coalesce(p_effective_from,now()),p_effective_to,auth.uid(),nullif(btrim(p_reason),'')) returning user_role_id into v_id;
 return v_id;
end;
$function$;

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
  'employee',case when v_hr then (select to_jsonb(e) || jsonb_build_object('department_name',d.department_name,'position_title',pos.position_title,'manager_name',mgr.display_name) from hr.employee_records e join hr.departments d on d.department_id=e.department_id join hr.positions pos on pos.position_id=e.position_id left join identity.profiles mgr on mgr.user_id=e.manager_user_id where e.user_id=p.user_id) else null end
 ) order by p.display_name) from identity.profiles p),'[]'::jsonb) else '[]'::jsonb end,
 'roles',case when v_roles then coalesce((select jsonb_agg(jsonb_build_object('role_id',r.role_id,'role_code',r.role_code,'role_name',r.role_name,'role_description',r.role_description,'scope_type',r.scope_type,'is_system_role',r.is_system_role,'is_active',r.is_active,'permission_codes',(select coalesce(jsonb_agg(pm.permission_code order by pm.permission_code),'[]'::jsonb) from identity.role_permissions rp join identity.permissions pm on pm.permission_id=rp.permission_id where rp.role_id=r.role_id and pm.is_active)) order by r.role_name) from identity.roles r),'[]'::jsonb) else '[]'::jsonb end,
 'departments',case when v_hr then coalesce((select jsonb_agg(jsonb_build_object('department_id',d.department_id,'department_code',d.department_code,'department_name',d.department_name,'parent_department_id',d.parent_department_id,'department_head_user_id',d.department_head_user_id,'is_active',d.is_active) order by d.department_name) from hr.departments d),'[]'::jsonb) else '[]'::jsonb end,
 'positions',case when v_hr then coalesce((select jsonb_agg(jsonb_build_object('position_id',p.position_id,'position_code',p.position_code,'position_title',p.position_title,'department_id',p.department_id,'reports_to_position_id',p.reports_to_position_id,'job_grade',p.job_grade,'position_description',p.position_description,'is_managerial',p.is_managerial,'is_active',p.is_active) order by p.position_title) from hr.positions p),'[]'::jsonb) else '[]'::jsonb end
 ) into v_result;
 return v_result;
end;
$function$;

do $seed$
declare d_board uuid; d_exec uuid; d_fin uuid; d_sales uuid; d_proc uuid; d_ops uuid; d_log uuid; d_hr uuid; d_audit uuid;
declare p_board uuid; p_md uuid; p_finm uuid; p_salesm uuid; p_procm uuid; p_opsm uuid; p_logm uuid; p_hrm uuid; p_audit uuid;
begin
 insert into hr.departments(department_code,department_name) values
 ('BOARD_GOV','Board & Governance'),('EXEC_OFFICE','Office of Managing Director'),('FINANCE','Finance'),('SALES','Sales & Customer Relations'),('PROCUREMENT','Procurement & Supplier Relations'),('OPERATIONS','Operations & Warehousing'),('LOGISTICS','Logistics & Distribution'),('PEOPLE','People & Administration'),('INTERNAL_AUDIT','Internal Audit')
 on conflict(department_code) do update set department_name=excluded.department_name;
 select department_id into d_board from hr.departments where department_code='BOARD_GOV';
 select department_id into d_exec from hr.departments where department_code='EXEC_OFFICE';
 select department_id into d_fin from hr.departments where department_code='FINANCE';
 select department_id into d_sales from hr.departments where department_code='SALES';
 select department_id into d_proc from hr.departments where department_code='PROCUREMENT';
 select department_id into d_ops from hr.departments where department_code='OPERATIONS';
 select department_id into d_log from hr.departments where department_code='LOGISTICS';
 select department_id into d_hr from hr.departments where department_code='PEOPLE';
 select department_id into d_audit from hr.departments where department_code='INTERNAL_AUDIT';
 insert into hr.positions(position_code,position_title,department_id,is_managerial,position_description) values
 ('BOARD_MEMBER','Board Member',d_board,true,'Non-executive governance and strategic oversight.'),
 ('MANAGING_DIRECTOR','Managing Director',d_exec,true,'Leads daily company operations under Board oversight.'),
 ('FINANCE_MANAGER','Finance Manager',d_fin,true,'Leads finance operations under delegated authority.'),
 ('SALES_MANAGER','Sales Manager',d_sales,true,'Leads sales and customer relationships.'),
 ('PROCUREMENT_MANAGER','Procurement Manager',d_proc,true,'Leads procurement and supplier management.'),
 ('OPERATIONS_MANAGER','Operations Manager',d_ops,true,'Leads warehouse and operational execution.'),
 ('LOGISTICS_MANAGER','Logistics Manager',d_log,true,'Leads distribution and delivery operations.'),
 ('HR_MANAGER','HR Manager',d_hr,true,'Leads people administration and workforce processes.'),
 ('INTERNAL_AUDITOR','Internal Auditor',d_audit,false,'Provides independent assurance and reports functionally to the Board.')
 on conflict(position_code) do update set position_title=excluded.position_title,department_id=excluded.department_id,is_managerial=excluded.is_managerial,position_description=excluded.position_description;
 select position_id into p_board from hr.positions where position_code='BOARD_MEMBER';
 select position_id into p_md from hr.positions where position_code='MANAGING_DIRECTOR';
 update hr.positions set reports_to_position_id=p_board where position_id=p_md;
 select position_id into p_finm from hr.positions where position_code='FINANCE_MANAGER';
 select position_id into p_salesm from hr.positions where position_code='SALES_MANAGER';
 select position_id into p_procm from hr.positions where position_code='PROCUREMENT_MANAGER';
 select position_id into p_opsm from hr.positions where position_code='OPERATIONS_MANAGER';
 select position_id into p_logm from hr.positions where position_code='LOGISTICS_MANAGER';
 select position_id into p_hrm from hr.positions where position_code='HR_MANAGER';
 select position_id into p_audit from hr.positions where position_code='INTERNAL_AUDITOR';
 update hr.positions set reports_to_position_id=p_md where position_id in (p_finm,p_salesm,p_procm,p_opsm,p_logm,p_hrm);
 update hr.positions set reports_to_position_id=p_board where position_id=p_audit;
end;
$seed$;
