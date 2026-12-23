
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
 'organisation_id',(select o.organisation_id from org.organisations o where o.organisation_code='MAEL-HQ' limit 1),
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
