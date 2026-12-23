
create or replace function public.get_my_staff_profile()
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_profile jsonb;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select jsonb_build_object('user_id',p.user_id,'display_name',p.display_name,'phone_number',p.phone_number,'preferred_language',p.preferred_language,'profile_status',p.profile_status,'last_seen_at',p.last_seen_at)
 into v_profile from identity.profiles p where p.user_id=auth.uid();
 if v_profile is null then raise exception 'Staff profile not found'; end if;
 return v_profile;
end;
$function$;

create or replace function public.provision_invited_profile(p_user_id uuid,p_display_name text,p_phone_number text)
returns void language plpgsql security definer set search_path=''
as $function$
declare v_org_id uuid;
begin
 if coalesce(auth.jwt()->>'role','')<>'service_role' then raise exception 'Service role required' using errcode='42501'; end if;
 if p_user_id is null or length(btrim(coalesce(p_display_name,'')))<2 then raise exception 'User ID and valid display name are required'; end if;
 insert into identity.profiles(user_id,display_name,phone_number,preferred_language,profile_status)
 values(p_user_id,btrim(p_display_name),nullif(btrim(p_phone_number),''),'en','ACTIVE')
 on conflict(user_id) do nothing;
 select organisation_id into v_org_id from org.organisations where organisation_code='MAEL-HQ' limit 1;
 if v_org_id is null then raise exception 'MAEL-HQ organisation record is missing'; end if;
 insert into org.organisation_memberships(organisation_id,user_id,membership_type,membership_status,effective_from)
 select v_org_id,p_user_id,'STANDARD','ACTIVE',now()
 where not exists(select 1 from org.organisation_memberships m where m.organisation_id=v_org_id and m.user_id=p_user_id and m.membership_status='ACTIVE');
end;
$function$;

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
 if v_scope='ORGANISATION' and not exists(select 1 from org.organisation_memberships m where m.organisation_id=p_organisation_id and m.user_id=p_user_id and m.membership_status='ACTIVE') then raise exception 'Employee must have an active organisation membership before role assignment'; end if;
 select coalesce(array_agg(pm.permission_code),'{}') into v_role_permissions from identity.role_permissions rp join identity.permissions pm on pm.permission_id=rp.permission_id where rp.role_id=p_role_id and pm.is_active;
 select coalesce(array_agg(p.permission_code),'{}') into v_actor_permissions from public.current_user_permissions(null::uuid) p;
 v_platform_admin:='platform.settings.manage'=any(v_actor_permissions);
 if not v_platform_admin and exists(select 1 from unnest(v_role_permissions) x where not x=any(v_actor_permissions)) then raise exception 'You cannot assign permissions you do not hold'; end if;
 if exists(select 1 from identity.user_roles ur where ur.user_id=p_user_id and ur.role_id=p_role_id and ur.organisation_id is not distinct from p_organisation_id and ur.revoked_at is null and (ur.effective_to is null or ur.effective_to>now())) then raise exception 'This role is already actively assigned'; end if;
 insert into identity.user_roles(user_id,role_id,organisation_id,effective_from,effective_to,assigned_by,assignment_reason)
 values(p_user_id,p_role_id,p_organisation_id,coalesce(p_effective_from,now()),p_effective_to,auth.uid(),nullif(btrim(p_reason),'')) returning user_role_id into v_id;
 return v_id;
end;
$function$;

revoke all on function public.get_my_staff_profile() from public,anon;
grant execute on function public.get_my_staff_profile() to authenticated;
