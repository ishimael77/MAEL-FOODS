create or replace function public.list_quality_inspectors()
returns jsonb language sql security definer set search_path=''
as $$
 select case when auth.uid() is not null and exists(select 1 from public.current_user_permissions(null::uuid) where permission_code='procurement.quality.inspect')
 then coalesce((select jsonb_agg(jsonb_build_object('user_id',p.user_id,'display_name',p.display_name) order by p.display_name)
 from identity.profiles p where p.profile_status='ACTIVE' and p.user_id<>auth.uid()),'[]'::jsonb) else null end;
$$;
revoke all on function public.list_quality_inspectors() from public,anon;
grant execute on function public.list_quality_inspectors() to authenticated;