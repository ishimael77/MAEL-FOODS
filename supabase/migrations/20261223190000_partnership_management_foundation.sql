-- Applied partnership management foundation.
create table if not exists public.partnership_records (
 partnership_id uuid primary key default gen_random_uuid(),
 organisation_id uuid not null references org.organisations(organisation_id),
 partner_name text not null check(length(trim(partner_name)) between 2 and 200),
 partner_category text not null check(partner_category in ('SOURCING','INTERNATIONAL_TRADE','LOGISTICS','QUALITY_CERTIFICATION','FINANCE_RISK','INSTITUTIONAL_TECHNOLOGY','OTHER')),
 country text,website_url text,contact_name text,contact_email text,contact_phone text,
 capability_summary text not null default '',proposed_collaboration text not null default '',
 due_diligence_status text not null default 'PENDING' check(due_diligence_status in ('PENDING','IN_REVIEW','VERIFIED','REJECTED')),
 relationship_status text not null default 'PROSPECT' check(relationship_status in ('PROSPECT','ACTIVE','ON_HOLD','CLOSED')),
 relationship_owner uuid references auth.users(id),next_review_date date,
 created_by uuid not null references auth.users(id),updated_by uuid references auth.users(id),
 created_at timestamptz not null default now(),updated_at timestamptz not null default now()
);
create table if not exists public.partnership_agreements (
 agreement_id uuid primary key default gen_random_uuid(),partnership_id uuid not null references public.partnership_records(partnership_id) on delete restrict,
 agreement_title text not null,agreement_type text not null default 'OTHER',reference_number text,effective_date date,expiry_date date,document_path text,
 status text not null default 'DRAFT' check(status in ('DRAFT','PENDING_APPROVAL','ACTIVE','EXPIRED','TERMINATED')),
 created_by uuid not null references auth.users(id),created_at timestamptz not null default now(),
 check(expiry_date is null or effective_date is null or expiry_date>=effective_date)
);
create table if not exists public.partnership_events (
 event_id uuid primary key default gen_random_uuid(),partnership_id uuid not null references public.partnership_records(partnership_id) on delete restrict,
 event_type text not null,from_value text,to_value text,reason text,actor_user_id uuid not null references auth.users(id),created_at timestamptz not null default now()
);
alter table public.partnership_records enable row level security;
alter table public.partnership_agreements enable row level security;
alter table public.partnership_events enable row level security;
revoke all on public.partnership_records,public.partnership_agreements,public.partnership_events from anon,authenticated;
insert into identity.permissions(permission_code,permission_name,domain_code,resource_code,action_code,permission_description,is_sensitive,is_active) values
('partnerships.records.read','Read partnership records','PARTNERSHIPS','RECORDS','READ','View partnership records and due diligence status',false,true),
('partnerships.records.manage','Manage partnership records','PARTNERSHIPS','RECORDS','MANAGE','Create and update partnership records',true,true),
('partnerships.diligence.review','Review partner due diligence','PARTNERSHIPS','DILIGENCE','REVIEW','Approve or reject partner due diligence',true,true),
('partnerships.agreements.manage','Manage partnership agreements','PARTNERSHIPS','AGREEMENTS','MANAGE','Create and update agreement metadata',true,true)
on conflict(permission_code) do update set permission_name=excluded.permission_name,permission_description=excluded.permission_description,is_active=true;
insert into identity.role_permissions(role_id,permission_id)
select r.role_id,p.permission_id from identity.roles r cross join identity.permissions p
where (r.role_code in ('PLATFORM_ADMIN','MANAGING_DIRECTOR') and p.permission_code like 'partnerships.%')
or (r.role_code='BOARD_MEMBER' and p.permission_code in ('partnerships.records.read','partnerships.diligence.review'))
or (r.role_code='PROCUREMENT_MANAGER' and p.permission_code in ('partnerships.records.read','partnerships.records.manage'))
on conflict do nothing;
create or replace function public.list_partnership_workspace() returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_org uuid;v_perms text[];v_partners jsonb;v_agreements jsonb;
begin
 if auth.uid() is null then raise exception 'Authentication required';end if;
 select organisation_id into v_org from org.organisations where organisation_code='MAEL-HQ' limit 1;
 select coalesce(array_agg(permission_code),'{}') into v_perms from identity.current_user_permissions(v_org);
 if not ('partnerships.records.read'=any(v_perms) or 'partnerships.records.manage'=any(v_perms) or 'partnerships.diligence.review'=any(v_perms) or 'partnerships.agreements.manage'=any(v_perms)) then raise exception 'Insufficient partnership permissions';end if;
 select coalesce(jsonb_agg(to_jsonb(x) order by x.updated_at desc),'[]'::jsonb) into v_partners from (select p.*,coalesce((select count(*) from public.partnership_agreements a where a.partnership_id=p.partnership_id),0) agreement_count from public.partnership_records p where p.organisation_id=v_org)x;
 select coalesce(jsonb_agg(to_jsonb(a) order by a.created_at desc),'[]'::jsonb) into v_agreements from public.partnership_agreements a join public.partnership_records p using(partnership_id) where p.organisation_id=v_org;
 return jsonb_build_object('partners',v_partners,'agreements',v_agreements);
end;$$;
create or replace function public.save_partnership_record(p_partnership_id uuid,p_partner_name text,p_partner_category text,p_country text,p_website_url text,p_contact_name text,p_contact_email text,p_contact_phone text,p_capability_summary text,p_proposed_collaboration text,p_relationship_owner uuid,p_next_review_date date) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_org uuid;v_perms text[];v_id uuid;
begin
 if auth.uid() is null then raise exception 'Authentication required';end if;
 select organisation_id into v_org from org.organisations where organisation_code='MAEL-HQ' limit 1;
 select coalesce(array_agg(permission_code),'{}') into v_perms from identity.current_user_permissions(v_org);
 if not ('partnerships.records.manage'=any(v_perms)) then raise exception 'Partnership management permission required';end if;
 if nullif(trim(p_partner_name),'') is null then raise exception 'Partner name is required';end if;
 if p_partnership_id is null then
 insert into public.partnership_records(organisation_id,partner_name,partner_category,country,website_url,contact_name,contact_email,contact_phone,capability_summary,proposed_collaboration,relationship_owner,next_review_date,created_by,updated_by)
 values(v_org,trim(p_partner_name),p_partner_category,p_country,nullif(trim(p_website_url),''),p_contact_name,p_contact_email,p_contact_phone,coalesce(p_capability_summary,''),coalesce(p_proposed_collaboration,''),p_relationship_owner,p_next_review_date,auth.uid(),auth.uid()) returning partnership_id into v_id;
 insert into public.partnership_events(partnership_id,event_type,to_value,actor_user_id) values(v_id,'CREATED',p_partner_category,auth.uid());
 else
 update public.partnership_records set partner_name=trim(p_partner_name),partner_category=p_partner_category,country=p_country,website_url=nullif(trim(p_website_url),''),contact_name=p_contact_name,contact_email=p_contact_email,contact_phone=p_contact_phone,capability_summary=coalesce(p_capability_summary,''),proposed_collaboration=coalesce(p_proposed_collaboration,''),relationship_owner=p_relationship_owner,next_review_date=p_next_review_date,updated_by=auth.uid(),updated_at=now() where partnership_id=p_partnership_id and organisation_id=v_org returning partnership_id into v_id;
 if v_id is null then raise exception 'Partnership record not found';end if;
 insert into public.partnership_events(partnership_id,event_type,actor_user_id) values(v_id,'UPDATED',auth.uid());end if;return v_id;
end;$$;
create or replace function public.review_partnership_due_diligence(p_partnership_id uuid,p_status text,p_reason text) returns void language plpgsql security definer set search_path=''
as $$
declare v_org uuid;v_perms text[];
begin
 if auth.uid() is null then raise exception 'Authentication required';end if;
 if p_status not in ('IN_REVIEW','VERIFIED','REJECTED') then raise exception 'Invalid due diligence status';end if;
 if nullif(trim(p_reason),'') is null then raise exception 'A review reason is required';end if;
 select organisation_id into v_org from org.organisations where organisation_code='MAEL-HQ' limit 1;
 select coalesce(array_agg(permission_code),'{}') into v_perms from identity.current_user_permissions(v_org);
 if not ('partnerships.diligence.review'=any(v_perms)) then raise exception 'Due diligence review permission required';end if;
 update public.partnership_records set due_diligence_status=p_status,updated_by=auth.uid(),updated_at=now() where partnership_id=p_partnership_id and organisation_id=v_org;
 if not found then raise exception 'Partnership record not found';end if;
 insert into public.partnership_events(partnership_id,event_type,to_value,reason,actor_user_id) values(p_partnership_id,'DUE_DILIGENCE_STATUS',p_status,trim(p_reason),auth.uid());
end;$$;
create or replace function public.save_partnership_agreement(p_partnership_id uuid,p_agreement_title text,p_agreement_type text,p_reference_number text,p_effective_date date,p_expiry_date date,p_document_path text) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_org uuid;v_perms text[];v_id uuid;
begin
 if auth.uid() is null then raise exception 'Authentication required';end if;
 select organisation_id into v_org from org.organisations where organisation_code='MAEL-HQ' limit 1;
 select coalesce(array_agg(permission_code),'{}') into v_perms from identity.current_user_permissions(v_org);
 if not ('partnerships.agreements.manage'=any(v_perms)) then raise exception 'Agreement management permission required';end if;
 if nullif(trim(p_agreement_title),'') is null then raise exception 'Agreement title is required';end if;
 if not exists(select 1 from public.partnership_records where partnership_id=p_partnership_id and organisation_id=v_org) then raise exception 'Partnership record not found';end if;
 insert into public.partnership_agreements(partnership_id,agreement_title,agreement_type,reference_number,effective_date,expiry_date,document_path,created_by) values(p_partnership_id,trim(p_agreement_title),p_agreement_type,p_reference_number,p_effective_date,p_expiry_date,nullif(trim(p_document_path),''),auth.uid()) returning agreement_id into v_id;
 insert into public.partnership_events(partnership_id,event_type,to_value,actor_user_id) values(p_partnership_id,'AGREEMENT_CREATED',v_id::text,auth.uid());return v_id;
end;$$;
revoke all on function public.list_partnership_workspace() from public,anon;
revoke all on function public.save_partnership_record(uuid,text,text,text,text,text,text,text,text,text,uuid,date) from public,anon;
revoke all on function public.review_partnership_due_diligence(uuid,text,text) from public,anon;
revoke all on function public.save_partnership_agreement(uuid,text,text,text,date,date,text) from public,anon;
grant execute on function public.list_partnership_workspace() to authenticated;
grant execute on function public.save_partnership_record(uuid,text,text,text,text,text,text,text,text,text,uuid,date) to authenticated;
grant execute on function public.review_partnership_due_diligence(uuid,text,text) to authenticated;
grant execute on function public.save_partnership_agreement(uuid,text,text,text,date,date,text) to authenticated;
