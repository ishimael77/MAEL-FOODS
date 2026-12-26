begin;

-- The EMS is scoped to MAEL-HQ. When the client asks for permissions without
-- an explicit organisation, resolve only the user's active MAEL-HQ membership.
-- This keeps organisation roles usable while preventing grants from unrelated
-- organisations from leaking into the MAEL FOODS workspace.
create or replace function identity.current_user_permissions(p_organisation_id uuid default null)
returns table(permission_code varchar(120),role_code varchar(80))
language sql
stable
security definer
set search_path=''
as $function$
 with target_org as (
  select coalesce(
   p_organisation_id,
   (select o.organisation_id from org.organisations o
    where o.organisation_code='MAEL-HQ'
    order by o.created_at
    limit 1)
  ) as organisation_id
 )
 select distinct p.permission_code,r.role_code
 from identity.user_roles ur
 join identity.profiles profile on profile.user_id=ur.user_id and profile.profile_status='ACTIVE'
 join identity.roles r on r.role_id=ur.role_id
 join identity.role_permissions rp on rp.role_id=r.role_id
 join identity.permissions p on p.permission_id=rp.permission_id
 cross join target_org t
 where ur.user_id=auth.uid()
  and auth.uid() is not null
  and r.is_active=true
  and p.is_active=true
  and ur.revoked_at is null
  and ur.effective_from<=now()
  and (ur.effective_to is null or ur.effective_to>now())
  and (
   (r.scope_type='SYSTEM' and ur.organisation_id is null)
   or
   (r.scope_type='ORGANISATION'
    and t.organisation_id is not null
    and ur.organisation_id=t.organisation_id
    and exists(
     select 1 from org.organisation_memberships m
     where m.user_id=ur.user_id
      and m.organisation_id=ur.organisation_id
      and m.membership_status='ACTIVE'
    ))
  );
$function$;

create or replace function identity.has_permission(p_permission_code varchar(120),p_organisation_id uuid default null)
returns boolean
language sql
stable
security definer
set search_path=''
as $function$
 select exists(
  select 1 from identity.current_user_permissions(p_organisation_id) up
  where up.permission_code=p_permission_code
 );
$function$;

revoke all on function identity.current_user_permissions(uuid) from public,anon;
revoke all on function identity.has_permission(varchar,uuid) from public,anon;
grant execute on function identity.current_user_permissions(uuid) to authenticated;
grant execute on function identity.has_permission(varchar,uuid) to authenticated;

comment on function identity.current_user_permissions(uuid) is
'Returns system grants and MAEL-HQ organisation grants only when the caller has an active MAEL-HQ membership; explicit organisation requests remain scoped to that organisation.';
comment on function identity.has_permission(varchar,uuid) is
'Checks effective permissions using active assignments and active organisation membership, defaulting to MAEL-HQ for the EMS workspace.';

commit;