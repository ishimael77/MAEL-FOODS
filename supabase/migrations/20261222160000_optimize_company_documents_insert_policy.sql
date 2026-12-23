drop policy if exists company_documents_insert on public.company_documents;
create policy company_documents_insert
on public.company_documents
for insert
to authenticated
with check (
  uploaded_by = (select auth.uid())
  and exists (
    select 1
    from identity.current_user_permissions(null::uuid) p
    where p.permission_code::text = 'documents.files.upload'
  )
);