-- Company-wide controlled document library: reports, policies, contracts and working files.
create table if not exists public.company_documents (
  document_id uuid primary key default gen_random_uuid(),
  title text not null check (length(btrim(title)) between 2 and 180),
  category text not null check (category in ('REPORT','POLICY','CONTRACT','FINANCE','PROCUREMENT','OPERATIONS','PEOPLE','LEGAL','OTHER')),
  description text,
  file_name text not null,
  storage_path text not null unique,
  mime_type text not null,
  file_size_bytes bigint not null check (file_size_bytes > 0 and file_size_bytes <= 26214400),
  uploaded_by uuid not null references auth.users(id),
  created_at timestamptz not null default now()
);
create index if not exists company_documents_category_created_idx on public.company_documents(category, created_at desc);
alter table public.company_documents enable row level security;
alter table public.company_documents force row level security;

insert into identity.permissions(permission_code,permission_name,domain_code,resource_code,action_code,permission_description,is_sensitive,is_active)
values
 ('documents.files.read','Read company documents','documents','files','read','View company document metadata and download permitted files.',false,true),
 ('documents.files.upload','Upload company documents','documents','files','upload','Upload company reports, policies and business documents.',false,true),
 ('documents.files.manage','Manage company documents','documents','files','manage','Delete or manage company document records and files.',true,true)
on conflict (permission_code) do update set permission_name=excluded.permission_name,permission_description=excluded.permission_description,is_active=true;

insert into identity.role_permissions(role_id,permission_id)
select r.role_id,p.permission_id
from identity.roles r cross join identity.permissions p
where r.role_code='PLATFORM_ADMIN'
  and p.permission_code in ('documents.files.read','documents.files.upload','documents.files.manage')
on conflict do nothing;

drop policy if exists company_documents_read on public.company_documents;
create policy company_documents_read on public.company_documents for select to authenticated
using (exists(select 1 from identity.current_user_permissions(null::uuid) p where p.permission_code='documents.files.read'));
drop policy if exists company_documents_insert on public.company_documents;
create policy company_documents_insert on public.company_documents for insert to authenticated
with check (uploaded_by=auth.uid() and exists(select 1 from identity.current_user_permissions(null::uuid) p where p.permission_code='documents.files.upload'));
drop policy if exists company_documents_delete on public.company_documents;
create policy company_documents_delete on public.company_documents for delete to authenticated
using (exists(select 1 from identity.current_user_permissions(null::uuid) p where p.permission_code='documents.files.manage'));

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('company-documents','company-documents',false,26214400,
 array['application/pdf','image/jpeg','image/png','application/msword','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.ms-excel','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','application/vnd.ms-powerpoint','application/vnd.openxmlformats-officedocument.presentationml.presentation','text/csv','text/plain'])
on conflict (id) do update set public=false,file_size_limit=26214400,allowed_mime_types=excluded.allowed_mime_types;

drop policy if exists company_documents_storage_read on storage.objects;
create policy company_documents_storage_read on storage.objects for select to authenticated
using (bucket_id='company-documents' and exists(select 1 from identity.current_user_permissions(null::uuid) p where p.permission_code='documents.files.read'));
drop policy if exists company_documents_storage_upload on storage.objects;
create policy company_documents_storage_upload on storage.objects for insert to authenticated
with check (bucket_id='company-documents' and exists(select 1 from identity.current_user_permissions(null::uuid) p where p.permission_code='documents.files.upload'));
drop policy if exists company_documents_storage_delete on storage.objects;
create policy company_documents_storage_delete on storage.objects for delete to authenticated
using (bucket_id='company-documents' and exists(select 1 from identity.current_user_permissions(null::uuid) p where p.permission_code='documents.files.manage'));

grant select,insert,delete on public.company_documents to authenticated;
