-- Partnership onboarding evidence workflow; applied to MAEL FOODS Supabase.
create table if not exists public.partnership_documents (
 document_id uuid primary key default gen_random_uuid(),
 partnership_id uuid not null references public.partnership_records(partnership_id) on delete restrict,
 document_type text not null check (document_type in ('REGISTRATION_CERTIFICATE','BUSINESS_LICENCE','TIN_CERTIFICATE','TAX_COMPLIANCE','BANK_CONFIRMATION','QUALITY_CERTIFICATE','INSURANCE','CAPABILITY_EVIDENCE','IDENTITY_DOCUMENT','OTHER')),
 document_name text not null check (length(trim(document_name)) between 2 and 200),
 storage_path text not null unique, issue_date date, expiry_date date,
 status text not null default 'SUBMITTED' check (status in ('SUBMITTED','UNDER_REVIEW','ACCEPTED','REJECTED','EXPIRED')),
 review_reason text, reviewed_by uuid references auth.users(id), reviewed_at timestamptz,
 uploaded_by uuid not null references auth.users(id), uploaded_at timestamptz not null default now(),
 check (expiry_date is null or issue_date is null or expiry_date >= issue_date)
);
create index if not exists partnership_documents_partner_idx on public.partnership_documents(partnership_id, uploaded_at desc);
create index if not exists partnership_documents_expiry_idx on public.partnership_documents(expiry_date) where expiry_date is not null;
alter table public.partnership_documents enable row level security;
revoke all on public.partnership_documents from anon, authenticated;
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('partnership-due-diligence','partnership-due-diligence',false,20971520,array['application/pdf','image/jpeg','image/png'])
on conflict (id) do update set public=false,file_size_limit=20971520,allowed_mime_types=array['application/pdf','image/jpeg','image/png'];
create or replace function public.list_partnership_documents(p_partnership_id uuid) returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_org uuid; v_perms text[];
begin
 if auth.uid() is null then raise exception 'Authentication required'; end if;
 select organisation_id into v_org from org.organisations where organisation_code='MAEL-HQ' limit 1;
 select coalesce(array_agg(permission_code),'{}') into v_perms from identity.current_user_permissions(v_org);
 if not ('partnerships.records.read'=any(v_perms) or 'partnerships.records.manage'=any(v_perms) or 'partnerships.diligence.review'=any(v_perms)) then raise exception 'Partnership document access denied'; end if;
 if not exists(select 1 from public.partnership_records where partnership_id=p_partnership_id and organisation_id=v_org) then raise exception 'Partner record not found'; end if;
 return coalesce((select jsonb_agg(to_jsonb(d) order by d.uploaded_at desc) from public.partnership_documents d where d.partnership_id=p_partnership_id),'[]'::jsonb);
end; $$;
create or replace function public.register_partnership_document(p_partnership_id uuid,p_document_type text,p_document_name text,p_storage_path text,p_issue_date date,p_expiry_date date) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_org uuid; v_perms text[]; v_id uuid;
begin
 if auth.uid() is null then raise exception 'Authentication required'; end if;
 select organisation_id into v_org from org.organisations where organisation_code='MAEL-HQ' limit 1;
 select coalesce(array_agg(permission_code),'{}') into v_perms from identity.current_user_permissions(v_org);
 if not ('partnerships.records.manage'=any(v_perms)) then raise exception 'Partner document upload permission required'; end if;
 if not exists(select 1 from public.partnership_records where partnership_id=p_partnership_id and organisation_id=v_org) then raise exception 'Partner record not found'; end if;
 if p_storage_path is null or p_storage_path not like p_partnership_id::text || '/%' then raise exception 'Invalid document storage path'; end if;
 insert into public.partnership_documents(partnership_id,document_type,document_name,storage_path,issue_date,expiry_date,uploaded_by)
 values(p_partnership_id,p_document_type,trim(p_document_name),p_storage_path,p_issue_date,p_expiry_date,auth.uid()) returning document_id into v_id;
 insert into public.partnership_events(partnership_id,event_type,to_value,actor_user_id) values(p_partnership_id,'DOCUMENT_SUBMITTED',v_id::text,auth.uid()); return v_id;
end; $$;
create or replace function public.review_partnership_document(p_document_id uuid,p_status text,p_reason text) returns void language plpgsql security definer set search_path=''
as $$
declare v_org uuid; v_perms text[]; v_partner uuid;
begin
 if auth.uid() is null then raise exception 'Authentication required'; end if;
 if p_status not in ('UNDER_REVIEW','ACCEPTED','REJECTED') then raise exception 'Invalid document review status'; end if;
 if nullif(trim(p_reason),'') is null then raise exception 'A review reason is required'; end if;
 select organisation_id into v_org from org.organisations where organisation_code='MAEL-HQ' limit 1;
 select coalesce(array_agg(permission_code),'{}') into v_perms from identity.current_user_permissions(v_org);
 if not ('partnerships.diligence.review'=any(v_perms)) then raise exception 'Due diligence review permission required'; end if;
 select d.partnership_id into v_partner from public.partnership_documents d join public.partnership_records p using(partnership_id) where d.document_id=p_document_id and p.organisation_id=v_org;
 if v_partner is null then raise exception 'Partner document not found'; end if;
 update public.partnership_documents set status=p_status,review_reason=trim(p_reason),reviewed_by=auth.uid(),reviewed_at=now() where document_id=p_document_id;
 insert into public.partnership_events(partnership_id,event_type,to_value,reason,actor_user_id) values(v_partner,'DOCUMENT_REVIEW',p_status || ':' || p_document_id::text,trim(p_reason),auth.uid());
end; $$;
drop policy if exists partnership_documents_upload on storage.objects;
create policy partnership_documents_upload on storage.objects for insert to authenticated with check (
 bucket_id='partnership-due-diligence' and exists(select 1 from public.partnership_records p where p.partnership_id::text=(storage.foldername(name))[1] and p.organisation_id=(select organisation_id from org.organisations where organisation_code='MAEL-HQ' limit 1) and 'partnerships.records.manage'=any(array(select permission_code from identity.current_user_permissions(p.organisation_id)))
);
drop policy if exists partnership_documents_read on storage.objects;
create policy partnership_documents_read on storage.objects for select to authenticated using (
 bucket_id='partnership-due-diligence' and exists(select 1 from public.partnership_documents d join public.partnership_records p using(partnership_id) where d.storage_path=name and p.organisation_id=(select organisation_id from org.organisations where organisation_code='MAEL-HQ' limit 1) and ('partnerships.records.read'=any(array(select permission_code from identity.current_user_permissions(p.organisation_id))) or 'partnerships.records.manage'=any(array(select permission_code from identity.current_user_permissions(p.organisation_id))) or 'partnerships.diligence.review'=any(array(select permission_code from identity.current_user_permissions(p.organisation_id))))
);
drop policy if exists partnership_documents_delete on storage.objects;
create policy partnership_documents_delete on storage.objects for delete to authenticated using (
 bucket_id='partnership-due-diligence' and exists(select 1 from public.partnership_records p where p.partnership_id::text=(storage.foldername(name))[1] and p.organisation_id=(select organisation_id from org.organisations where organisation_code='MAEL-HQ' limit 1) and 'partnerships.records.manage'=any(array(select permission_code from identity.current_user_permissions(p.organisation_id)))
);
revoke all on function public.list_partnership_documents(uuid) from public,anon;
revoke all on function public.register_partnership_document(uuid,text,text,text,date,date) from public,anon;
revoke all on function public.review_partnership_document(uuid,text,text) from public,anon;
grant execute on function public.list_partnership_documents(uuid) to authenticated;
grant execute on function public.register_partnership_document(uuid,text,text,text,date,date) to authenticated;
grant execute on function public.review_partnership_document(uuid,text,text) to authenticated;
