
create or replace function public.current_user_permissions(p_organisation_id uuid default null::uuid)
returns table(permission_code character varying,role_code character varying)
language sql stable security definer set search_path=''
as $function$
 select up.permission_code,up.role_code
 from identity.current_user_permissions(
   coalesce(p_organisation_id,(select o.organisation_id from org.organisations o where o.organisation_code='MAEL-HQ' limit 1))
 ) as up;
$function$;
revoke all on function public.current_user_permissions(uuid) from public,anon;
grant execute on function public.current_user_permissions(uuid) to authenticated;
