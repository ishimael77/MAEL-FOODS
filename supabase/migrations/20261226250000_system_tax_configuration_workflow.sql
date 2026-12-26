begin;
create table if not exists core.tax_configuration_requests(
 tax_configuration_request_id uuid primary key default gen_random_uuid(),
 request_number varchar(40) not null unique,
 request_type varchar(24) not null check(request_type in ('CREATE_CODE_RATE','ADD_RATE')),
 tax_code_id uuid references core.tax_codes(tax_code_id) on delete restrict,
 proposed_tax_code varchar(32),
 proposed_tax_name varchar(120),
 country_id uuid references core.countries(country_id) on delete restrict,
 tax_category varchar(40),
 calculation_method varchar(24),
 description text,
 rate_value numeric(18,6) not null check(rate_value>0),
 rate_basis varchar(24) not null,
 effective_from date not null,
 effective_to date,
 legal_reference varchar(255) not null,
 approval_reference varchar(255) not null,
 request_status varchar(20) not null default 'PENDING' check(request_status in ('PENDING','APPROVED','REJECTED','APPLIED')),
 requested_by uuid not null references identity.profiles(user_id) on delete restrict,
 requested_at timestamptz not null default now(),
 decided_by uuid references identity.profiles(user_id) on delete restrict,
 decided_at timestamptz,
 decision_note text,
 applied_by uuid references identity.profiles(user_id) on delete restrict,
 applied_at timestamptz,
 created_tax_code_id uuid references core.tax_codes(tax_code_id) on delete restrict,
 created_tax_rate_id uuid references core.tax_rates(tax_rate_id) on delete restrict,
 check(effective_to is null or effective_to>=effective_from),
 check((request_type='CREATE_CODE_RATE' and proposed_tax_code is not null and proposed_tax_name is not null and country_id is not null and tax_category is not null and calculation_method is not null)
    or (request_type='ADD_RATE' and tax_code_id is not null))
);
alter table core.tax_configuration_requests enable row level security;
revoke all on core.tax_configuration_requests from public,anon,authenticated;

insert into identity.permissions(permission_code,permission_name,domain_code,resource_code,action_code,permission_description,is_sensitive)
values
('system.settings.tax.read','View tax configuration requests','SYSTEM','TAX_SETTINGS','READ','View tax code and rate configuration requests.',false),
('system.settings.tax.propose','Propose tax code or rate changes','SYSTEM','TAX_SETTINGS','PROPOSE','Propose tax configuration with verified legal and approval references.',true),
('system.settings.tax.approve','Approve or reject tax configuration requests','SYSTEM','TAX_SETTINGS','APPROVE','Independently approve or reject tax configuration proposals.',true),
('system.settings.tax.apply','Apply approved tax configuration','SYSTEM','TAX_SETTINGS','APPLY','Apply approved tax code and rate changes to the active reference tables.',true)
on conflict(permission_code) do update set permission_name=excluded.permission_name,permission_description=excluded.permission_description,is_active=true,is_sensitive=excluded.is_sensitive;

create or replace function public.list_tax_configuration_requests()
returns jsonb language plpgsql stable security definer set search_path=''
as $f$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('system.settings.tax.read',null) then raise exception 'Tax settings read permission required' using errcode='42501'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object(
  'tax_configuration_request_id',r.tax_configuration_request_id,'request_number',r.request_number,
  'request_type',r.request_type,'tax_code_id',r.tax_code_id,'tax_code',coalesce(r.proposed_tax_code,c.tax_code),
  'tax_name',coalesce(r.proposed_tax_name,c.tax_name),'country_id',coalesce(r.country_id,c.country_id),
  'tax_category',coalesce(r.tax_category,c.tax_category),'calculation_method',coalesce(r.calculation_method,c.calculation_method),
  'rate_value',r.rate_value,'rate_basis',r.rate_basis,'effective_from',r.effective_from,'effective_to',r.effective_to,
  'legal_reference',r.legal_reference,'approval_reference',r.approval_reference,'request_status',r.request_status,
  'requested_by',r.requested_by,'requested_at',r.requested_at,'decided_by',r.decided_by,'decided_at',r.decided_at,
  'decision_note',r.decision_note,'applied_by',r.applied_by,'applied_at',r.applied_at
 ) order by r.requested_at desc) from core.tax_configuration_requests r left join core.tax_codes c on c.tax_code_id=r.tax_code_id),'[]'::jsonb);
end;$f$;

create or replace function public.create_tax_configuration_request(
 p_tax_code_id uuid,p_tax_code varchar,p_tax_name varchar,p_country_id uuid,p_tax_category varchar,
 p_calculation_method varchar,p_description text,p_rate_value numeric,p_rate_basis varchar,
 p_effective_from date,p_effective_to date,p_legal_reference varchar,p_approval_reference varchar
)
returns uuid language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_type varchar(24);v_id uuid:=gen_random_uuid();v_number varchar(40);
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('system.settings.tax.propose',null) then raise exception 'Tax configuration proposal permission required' using errcode='42501'; end if;
 if p_rate_value is null or p_rate_value<=0 or (upper(p_rate_basis)='PERCENTAGE' and p_rate_value>100) then raise exception 'Tax rate value is invalid for its rate basis'; end if;
 if p_effective_from is null or (p_effective_to is not null and p_effective_to<p_effective_from) then raise exception 'Valid effective dates are required'; end if;
 if length(btrim(coalesce(p_legal_reference,'')))<3 or length(btrim(coalesce(p_approval_reference,'')))<3 then raise exception 'Verified legal reference and internal approval reference are required'; end if;
 if p_tax_code_id is null then
  if nullif(btrim(p_tax_code),'') is null or upper(btrim(p_tax_code)) !~ '^[A-Z0-9_-]+$' or nullif(btrim(p_tax_name),'') is null
   or p_country_id is null or nullif(btrim(p_tax_category),'') is null or p_calculation_method not in ('INCLUSIVE','EXCLUSIVE') then
   raise exception 'New tax code requires code, name, country, category and calculation method';
  end if;
  if exists(select 1 from core.tax_codes where tax_code=upper(btrim(p_tax_code))) then raise exception 'Tax code already exists'; end if;
  v_type:='CREATE_CODE_RATE';
 else
  if not exists(select 1 from core.tax_codes where tax_code_id=p_tax_code_id) then raise exception 'Selected tax code does not exist'; end if;
  v_type:='ADD_RATE';
 end if;
 v_number:='TAXREQ-'||to_char(clock_timestamp(),'YYYYMMDD')||'-'||upper(substr(replace(v_id::text,'-',''),1,8));
 insert into core.tax_configuration_requests(tax_configuration_request_id,request_number,request_type,tax_code_id,proposed_tax_code,proposed_tax_name,country_id,tax_category,calculation_method,description,rate_value,rate_basis,effective_from,effective_to,legal_reference,approval_reference,requested_by)
 values(v_id,v_number,v_type,p_tax_code_id,case when v_type='CREATE_CODE_RATE' then upper(btrim(p_tax_code)) end,case when v_type='CREATE_CODE_RATE' then btrim(p_tax_name) end,case when v_type='CREATE_CODE_RATE' then p_country_id end,case when v_type='CREATE_CODE_RATE' then btrim(p_tax_category) end,case when v_type='CREATE_CODE_RATE' then p_calculation_method end,nullif(btrim(p_description),''),p_rate_value,upper(btrim(p_rate_basis)),p_effective_from,p_effective_to,btrim(p_legal_reference),btrim(p_approval_reference),v_user);
 return v_id;
end;$f$;

create or replace function public.decide_tax_configuration_request(p_tax_configuration_request_id uuid,p_decision text,p_note text)
returns void language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_req core.tax_configuration_requests%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('system.settings.tax.approve',null) then raise exception 'Tax configuration approval permission required' using errcode='42501'; end if;
 if p_decision not in ('APPROVE','REJECT') or length(btrim(coalesce(p_note,'')))<5 then raise exception 'Decision and explanatory note are required'; end if;
 select * into v_req from core.tax_configuration_requests where tax_configuration_request_id=p_tax_configuration_request_id for update;
 if not found or v_req.request_status<>'PENDING' then raise exception 'Tax configuration request is not pending'; end if;
 if v_req.requested_by=v_user then raise exception 'Requester cannot approve or reject their own tax configuration'; end if;
 update core.tax_configuration_requests set request_status=case when p_decision='APPROVE' then 'APPROVED' else 'REJECTED' end,
  decided_by=v_user,decided_at=now(),decision_note=btrim(p_note)
 where tax_configuration_request_id=p_tax_configuration_request_id;
end;$f$;

create or replace function public.apply_tax_configuration_request(p_tax_configuration_request_id uuid)
returns uuid language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_req core.tax_configuration_requests%rowtype;v_code uuid;v_rate uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('system.settings.tax.apply',null) then raise exception 'Tax configuration apply permission required' using errcode='42501'; end if;
 select * into v_req from core.tax_configuration_requests where tax_configuration_request_id=p_tax_configuration_request_id for update;
 if not found or v_req.request_status<>'APPROVED' then raise exception 'Only approved tax configuration requests can be applied'; end if;
 if v_req.requested_by=v_user then raise exception 'Requester cannot apply their own tax configuration'; end if;
 if v_req.decided_by=v_user then raise exception 'Approver cannot apply the same tax configuration'; end if;
 if v_req.request_type='CREATE_CODE_RATE' then
  if exists(select 1 from core.tax_codes where tax_code=v_req.proposed_tax_code) then raise exception 'Proposed tax code already exists'; end if;
  insert into core.tax_codes(tax_code,tax_name,country_id,tax_category,calculation_method,description,is_active)
  values(v_req.proposed_tax_code,v_req.proposed_tax_name,v_req.country_id,v_req.tax_category,v_req.calculation_method,v_req.description,true)
  returning tax_code_id into v_code;
 else
  v_code:=v_req.tax_code_id;
 end if;
 insert into core.tax_rates(tax_code_id,rate_value,effective_from,effective_to,legal_reference,approval_reference,is_active,created_by,rate_basis)
 values(v_code,v_req.rate_value,v_req.effective_from,v_req.effective_to,v_req.legal_reference,v_req.approval_reference,true,v_user,v_req.rate_basis)
 returning tax_rate_id into v_rate;
 update core.tax_configuration_requests set request_status='APPLIED',applied_by=v_user,applied_at=now(),created_tax_code_id=v_code,created_tax_rate_id=v_rate
 where tax_configuration_request_id=p_tax_configuration_request_id;
 return v_rate;
end;$f$;

revoke all on function public.list_tax_configuration_requests() from public,anon;
revoke all on function public.create_tax_configuration_request(uuid,varchar,varchar,uuid,varchar,varchar,text,numeric,varchar,date,date,varchar,varchar) from public,anon;
revoke all on function public.decide_tax_configuration_request(uuid,text,text) from public,anon;
revoke all on function public.apply_tax_configuration_request(uuid) from public,anon;
grant execute on function public.list_tax_configuration_requests() to authenticated;
grant execute on function public.create_tax_configuration_request(uuid,varchar,varchar,uuid,varchar,varchar,text,numeric,varchar,date,date,varchar,varchar) to authenticated;
grant execute on function public.decide_tax_configuration_request(uuid,text,text) to authenticated;
grant execute on function public.apply_tax_configuration_request(uuid) to authenticated;
commit;