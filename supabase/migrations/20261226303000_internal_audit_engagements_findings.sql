begin;

insert into identity.permissions(permission_code,permission_name,domain_code,resource_code,action_code,permission_description,is_sensitive)
values
 ('audit.findings.respond','Respond to internal audit findings','AUDIT','FINDINGS','RESPOND','Submit management responses and corrective-action progress for assigned audit findings.',true),
 ('audit.findings.verify','Independently verify internal audit corrective actions','AUDIT','FINDINGS','VERIFY','Independently verify or reopen audit findings.',true),
 ('audit.findings.accept_risk','Approve formal acceptance of internal audit risk','AUDIT','FINDINGS','ACCEPT_RISK','Record Board-approved acceptance of an internal audit finding with a resolution reference.',true)
on conflict(permission_code) do update
set permission_name=excluded.permission_name,permission_description=excluded.permission_description,is_active=true,is_sensitive=true;

-- Role-based access: Internal Audit is independent; Board/MD have read-only oversight.
-- Operational managers/officers may respond only to findings assigned to their own user.
insert into identity.role_permissions(role_id,permission_id)
select r.role_id,p.permission_id
from identity.roles r
join identity.permissions p on p.permission_code in ('audit.records.read','audit.records.perform','audit.records.export','audit.findings.verify')
where r.role_code='INTERNAL_AUDITOR' and r.is_active
on conflict do nothing;

insert into identity.role_permissions(role_id,permission_id)
select r.role_id,p.permission_id
from identity.roles r
join identity.permissions p on p.permission_code='audit.records.read'
where r.role_code in ('BOARD_MEMBER','MANAGING_DIRECTOR') and r.is_active
on conflict do nothing;

-- Formal risk acceptance is a Board decision, not an Internal Audit decision.
insert into identity.role_permissions(role_id,permission_id)
select r.role_id,p.permission_id
from identity.roles r
join identity.permissions p on p.permission_code='audit.findings.accept_risk'
where r.role_code='BOARD_MEMBER' and r.is_active
on conflict do nothing;

insert into identity.role_permissions(role_id,permission_id)
select r.role_id,p.permission_id
from identity.roles r
join identity.permissions p on p.permission_code='audit.findings.respond'
where r.role_code in ('FINANCE_MANAGER','FINANCE_OFFICER','HR_MANAGER','LOGISTICS_MANAGER','LOGISTICS_OFFICER',
 'OPERATIONS_MANAGER','PROCUREMENT_MANAGER','PROCUREMENT_OFFICER','QUALITY_INSPECTOR','SALES_MANAGER',
 'SALES_OFFICER','WAREHOUSE_MANAGER','WAREHOUSE_OFFICER','CUSTOMER_SERVICE_OFFICER')
 and r.is_active
on conflict do nothing;

create table if not exists governance.internal_audit_engagements(
 internal_audit_engagement_id uuid primary key default gen_random_uuid(),
 engagement_number varchar(40) not null unique,
 engagement_title varchar(180) not null,
 audit_type varchar(32) not null check(audit_type in ('FINANCIAL','OPERATIONAL','COMPLIANCE','PROCUREMENT','INVENTORY','IT_SECURITY','FOLLOW_UP')),
 scope_description text not null,
 objectives text not null,
 auditee_department varchar(120) not null,
 lead_auditor_id uuid not null references identity.profiles(user_id) on delete restrict,
 planned_start_date date not null,
 planned_end_date date not null,
 engagement_status varchar(24) not null default 'PLANNED'
  check(engagement_status in ('PLANNED','FIELDWORK','REPORTING','COMPLETED','CANCELLED')),
 created_by uuid not null references identity.profiles(user_id) on delete restrict,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 constraint ck_audit_engagement_dates check(planned_end_date>=planned_start_date)
);

create table if not exists governance.internal_audit_findings(
 internal_audit_finding_id uuid primary key default gen_random_uuid(),
 internal_audit_engagement_id uuid not null references governance.internal_audit_engagements(internal_audit_engagement_id) on delete restrict,
 finding_number varchar(50) not null unique,
 finding_title varchar(180) not null,
 criteria text not null,
 condition_found text not null,
 root_cause text not null,
 risk_effect text not null,
 severity varchar(16) not null check(severity in ('LOW','MODERATE','HIGH','CRITICAL')),
 recommendation text not null,
 action_owner_id uuid not null references identity.profiles(user_id) on delete restrict,
 action_due_date date not null,
 finding_status varchar(28) not null default 'OPEN'
  check(finding_status in ('OPEN','IN_PROGRESS','READY_FOR_VERIFICATION','CLOSED','ACCEPTED_RISK','REOPENED')),
 management_response text,
 management_response_at timestamptz,
 last_progress_note text,
 last_progress_at timestamptz,
 verified_by uuid references identity.profiles(user_id) on delete restrict,
 verified_at timestamptz,
 verification_notes text,
 created_by uuid not null references identity.profiles(user_id) on delete restrict,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 constraint ck_audit_finding_verification check(
  (finding_status in ('CLOSED','ACCEPTED_RISK') and verified_by is not null and verified_at is not null and verification_notes is not null)
  or (finding_status not in ('CLOSED','ACCEPTED_RISK') and verified_by is null and verified_at is null)
 )
);

create table if not exists governance.internal_audit_action_events(
 internal_audit_action_event_id uuid primary key default gen_random_uuid(),
 internal_audit_engagement_id uuid not null references governance.internal_audit_engagements(internal_audit_engagement_id) on delete restrict,
 internal_audit_finding_id uuid references governance.internal_audit_findings(internal_audit_finding_id) on delete restrict,
 event_type varchar(40) not null check(event_type in ('ENGAGEMENT_CREATED','ENGAGEMENT_STATUS_CHANGED','FINDING_RAISED','MANAGEMENT_RESPONSE','PROGRESS_UPDATED','SUBMITTED_FOR_VERIFICATION','VERIFIED_CLOSED','ACCEPTED_RISK','REOPENED')),
 event_data jsonb not null default '{}'::jsonb,
 actor_id uuid not null references identity.profiles(user_id) on delete restrict,
 occurred_at timestamptz not null default now()
);

create index if not exists internal_audit_engagement_status_idx on governance.internal_audit_engagements(engagement_status,planned_start_date);
create index if not exists internal_audit_findings_owner_status_idx on governance.internal_audit_findings(action_owner_id,finding_status,action_due_date);
create index if not exists internal_audit_findings_engagement_idx on governance.internal_audit_findings(internal_audit_engagement_id,created_at desc);

alter table governance.internal_audit_engagements enable row level security;
alter table governance.internal_audit_findings enable row level security;
alter table governance.internal_audit_action_events enable row level security;
revoke all on governance.internal_audit_engagements,governance.internal_audit_findings,governance.internal_audit_action_events from public,anon,authenticated;
grant select,insert,update on governance.internal_audit_engagements,governance.internal_audit_findings,governance.internal_audit_action_events to service_role;

create or replace function public.list_internal_audit_workspace()
returns jsonb language plpgsql stable security definer set search_path=''
as $f$
declare v_full boolean:=public.has_permission('audit.records.read',null) or public.has_permission('audit.records.perform',null) or public.has_permission('audit.findings.verify',null) or public.has_permission('audit.findings.accept_risk',null);
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not v_full and not public.has_permission('audit.findings.respond',null) then raise exception 'Internal audit read permission required' using errcode='42501'; end if;
 return jsonb_build_object(
  'engagements',coalesce((select jsonb_agg(jsonb_build_object(
   'internal_audit_engagement_id',e.internal_audit_engagement_id,'engagement_number',e.engagement_number,
   'engagement_title',e.engagement_title,'audit_type',e.audit_type,'scope_description',e.scope_description,
   'objectives',e.objectives,'auditee_department',e.auditee_department,'lead_auditor_id',e.lead_auditor_id,
   'planned_start_date',e.planned_start_date,'planned_end_date',e.planned_end_date,'engagement_status',e.engagement_status,
   'finding_count',(select count(*) from governance.internal_audit_findings f where f.internal_audit_engagement_id=e.internal_audit_engagement_id)
  ) order by e.planned_start_date desc) from governance.internal_audit_engagements e where v_full or exists(select 1 from governance.internal_audit_findings f where f.internal_audit_engagement_id=e.internal_audit_engagement_id and f.action_owner_id=auth.uid())),'[]'::jsonb),
  'action_owners',coalesce((select jsonb_agg(jsonb_build_object('user_id',p.user_id,'display_name',coalesce(nullif(p.display_name,''),'Team member')) order by p.display_name) from identity.profiles p
   where v_full and p.profile_status='ACTIVE'
    and exists(select 1 from identity.user_roles ur
     join identity.roles r on r.role_id=ur.role_id and r.is_active
     join identity.role_permissions rp on rp.role_id=r.role_id
     join identity.permissions pm on pm.permission_id=rp.permission_id and pm.is_active
     where ur.user_id=p.user_id and pm.permission_code='audit.findings.respond'
      and ur.revoked_at is null and ur.effective_from<=now() and (ur.effective_to is null or ur.effective_to>now())
      and ((r.scope_type='SYSTEM' and ur.organisation_id is null)
       or (r.scope_type='ORGANISATION' and ur.organisation_id is not null
        and exists(select 1 from org.organisation_memberships m where m.user_id=ur.user_id and m.organisation_id=ur.organisation_id and m.membership_status='ACTIVE'))))
  ),'[]'::jsonb),
  'events',coalesce((select jsonb_agg(jsonb_build_object(
   'internal_audit_action_event_id',ev.internal_audit_action_event_id,'internal_audit_engagement_id',ev.internal_audit_engagement_id,
   'internal_audit_finding_id',ev.internal_audit_finding_id,'event_type',ev.event_type,'event_data',ev.event_data,
   'actor_id',ev.actor_id,'occurred_at',ev.occurred_at
  ) order by ev.occurred_at desc) from governance.internal_audit_action_events ev where v_full or ev.actor_id=auth.uid() or exists(select 1 from governance.internal_audit_findings f where f.internal_audit_finding_id=ev.internal_audit_finding_id and f.action_owner_id=auth.uid())),'[]'::jsonb),
  'findings',coalesce((select jsonb_agg(jsonb_build_object(
   'internal_audit_finding_id',f.internal_audit_finding_id,'internal_audit_engagement_id',f.internal_audit_engagement_id,
   'engagement_number',e.engagement_number,'engagement_title',e.engagement_title,
   'finding_number',f.finding_number,'finding_title',f.finding_title,'criteria',f.criteria,
   'condition_found',f.condition_found,'root_cause',f.root_cause,'risk_effect',f.risk_effect,
   'severity',f.severity,'recommendation',f.recommendation,'action_owner_id',f.action_owner_id,
   'action_due_date',f.action_due_date,'finding_status',f.finding_status,
   'management_response',f.management_response,'management_response_at',f.management_response_at,
   'last_progress_note',f.last_progress_note,'last_progress_at',f.last_progress_at,
   'verified_by',f.verified_by,'verified_at',f.verified_at,'verification_notes',f.verification_notes,
   'created_by',f.created_by,'created_at',f.created_at
  ) order by case f.severity when 'CRITICAL' then 1 when 'HIGH' then 2 when 'MODERATE' then 3 else 4 end,f.action_due_date)
  from governance.internal_audit_findings f join governance.internal_audit_engagements e using(internal_audit_engagement_id) where v_full or f.action_owner_id=auth.uid()),'[]'::jsonb)
 );
end;$f$;

create or replace function public.create_internal_audit_engagement(
 p_engagement_number varchar,p_engagement_title varchar,p_audit_type varchar,p_scope_description text,
 p_objectives text,p_auditee_department varchar,p_planned_start_date date,p_planned_end_date date
) returns uuid language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_id uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('audit.records.perform',null) then raise exception 'Internal audit execution permission required' using errcode='42501'; end if;
 if nullif(btrim(p_engagement_number),'') is null or nullif(btrim(p_engagement_title),'') is null
  or nullif(btrim(p_scope_description),'') is null or nullif(btrim(p_objectives),'') is null
  or nullif(btrim(p_auditee_department),'') is null or p_planned_start_date is null
  or p_planned_end_date is null or p_planned_end_date<p_planned_start_date then
  raise exception 'Complete engagement details and a valid date range are required';
 end if;
 if p_audit_type not in ('FINANCIAL','OPERATIONAL','COMPLIANCE','PROCUREMENT','INVENTORY','IT_SECURITY','FOLLOW_UP') then raise exception 'Unsupported audit type'; end if;
 insert into governance.internal_audit_engagements(engagement_number,engagement_title,audit_type,scope_description,objectives,auditee_department,lead_auditor_id,planned_start_date,planned_end_date,created_by)
 values(upper(btrim(p_engagement_number)),btrim(p_engagement_title),p_audit_type,btrim(p_scope_description),btrim(p_objectives),btrim(p_auditee_department),v_user,p_planned_start_date,p_planned_end_date,v_user)
 returning internal_audit_engagement_id into v_id;
 insert into governance.internal_audit_action_events(internal_audit_engagement_id,event_type,event_data,actor_id)
 values(v_id,'ENGAGEMENT_CREATED',jsonb_build_object('engagement_number',upper(btrim(p_engagement_number)),'audit_type',p_audit_type),v_user);
 return v_id;
end;$f$;

create or replace function public.set_internal_audit_engagement_status(p_engagement_id uuid,p_status varchar,p_reason text)
returns void language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_e governance.internal_audit_engagements%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('audit.records.perform',null) then raise exception 'Internal audit execution permission required' using errcode='42501'; end if;
 if p_status is null or p_status not in ('FIELDWORK','REPORTING','COMPLETED','CANCELLED') or nullif(btrim(p_reason),'') is null then raise exception 'Valid status and reason are required'; end if;
 select * into v_e from governance.internal_audit_engagements where internal_audit_engagement_id=p_engagement_id for update;
 if not found or v_e.lead_auditor_id<>v_user then raise exception 'Only the assigned lead auditor may change this engagement'; end if;
 if v_e.engagement_status in ('COMPLETED','CANCELLED') then raise exception 'Closed engagements cannot be changed'; end if;
 if p_status='COMPLETED' and exists(select 1 from governance.internal_audit_findings where internal_audit_engagement_id=p_engagement_id and finding_status not in ('CLOSED','ACCEPTED_RISK')) then
  raise exception 'All findings must be closed or formally accepted as risk before completing the engagement';
 end if;
 update governance.internal_audit_engagements set engagement_status=p_status,updated_at=now() where internal_audit_engagement_id=p_engagement_id;
 insert into governance.internal_audit_action_events(internal_audit_engagement_id,event_type,event_data,actor_id)
 values(p_engagement_id,'ENGAGEMENT_STATUS_CHANGED',jsonb_build_object('from',v_e.engagement_status,'to',p_status,'reason',btrim(p_reason)),v_user);
end;$f$;

create or replace function public.create_internal_audit_finding(
 p_engagement_id uuid,p_finding_number varchar,p_finding_title varchar,p_criteria text,
 p_condition_found text,p_root_cause text,p_risk_effect text,p_severity varchar,
 p_recommendation text,p_action_owner_id uuid,p_action_due_date date
) returns uuid language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_e governance.internal_audit_engagements%rowtype;v_id uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('audit.records.perform',null) then raise exception 'Internal audit execution permission required' using errcode='42501'; end if;
 select * into v_e from governance.internal_audit_engagements where internal_audit_engagement_id=p_engagement_id for update;
 if not found or v_e.lead_auditor_id<>v_user or v_e.engagement_status not in ('FIELDWORK','REPORTING') then raise exception 'Finding must be raised by the assigned auditor during fieldwork or reporting'; end if;
 if p_action_owner_id is null or p_action_owner_id=v_user
  or not exists(select 1 from identity.profiles where user_id=p_action_owner_id and profile_status='ACTIVE')
  or not exists(select 1 from identity.user_roles ur
   join identity.roles r on r.role_id=ur.role_id and r.is_active
   join identity.role_permissions rp on rp.role_id=r.role_id
   join identity.permissions pm on pm.permission_id=rp.permission_id and pm.is_active
   where ur.user_id=p_action_owner_id and pm.permission_code='audit.findings.respond'
    and ur.revoked_at is null and ur.effective_from<=now() and (ur.effective_to is null or ur.effective_to>now())
    and ((r.scope_type='SYSTEM' and ur.organisation_id is null)
     or (r.scope_type='ORGANISATION' and ur.organisation_id is not null
      and exists(select 1 from org.organisation_memberships m where m.user_id=ur.user_id and m.organisation_id=ur.organisation_id and m.membership_status='ACTIVE')))) then
  raise exception 'An active, authorised management action owner different from the auditor is required';
 end if;
 if nullif(btrim(p_finding_number),'') is null or nullif(btrim(p_finding_title),'') is null
  or nullif(btrim(p_criteria),'') is null or nullif(btrim(p_condition_found),'') is null
  or nullif(btrim(p_root_cause),'') is null or nullif(btrim(p_risk_effect),'') is null
  or nullif(btrim(p_recommendation),'') is null or p_action_due_date is null then raise exception 'All finding details and a due date are required'; end if;
 if p_severity is null or p_severity not in ('LOW','MODERATE','HIGH','CRITICAL') then raise exception 'Unsupported finding severity'; end if;
 insert into governance.internal_audit_findings(internal_audit_engagement_id,finding_number,finding_title,criteria,condition_found,root_cause,risk_effect,severity,recommendation,action_owner_id,action_due_date,created_by)
 values(p_engagement_id,upper(btrim(p_finding_number)),btrim(p_finding_title),btrim(p_criteria),btrim(p_condition_found),btrim(p_root_cause),btrim(p_risk_effect),p_severity,btrim(p_recommendation),p_action_owner_id,p_action_due_date,v_user)
 returning internal_audit_finding_id into v_id;
 insert into governance.internal_audit_action_events(internal_audit_engagement_id,internal_audit_finding_id,event_type,event_data,actor_id)
 values(p_engagement_id,v_id,'FINDING_RAISED',jsonb_build_object('finding_number',upper(btrim(p_finding_number)),'severity',p_severity,'action_owner_id',p_action_owner_id),v_user);
 return v_id;
end;$f$;

create or replace function public.respond_internal_audit_finding(p_finding_id uuid,p_response text,p_progress_note text,p_ready_for_verification boolean default false)
returns void language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_f governance.internal_audit_findings%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('audit.findings.respond',null) then raise exception 'Audit finding response permission required' using errcode='42501'; end if;
 select * into v_f from governance.internal_audit_findings where internal_audit_finding_id=p_finding_id for update;
 if not found or v_f.action_owner_id<>v_user then raise exception 'Only the assigned management action owner may respond'; end if;
 if v_f.finding_status not in ('OPEN','IN_PROGRESS','REOPENED') then raise exception 'Finding is not open for management action'; end if;
 if nullif(btrim(coalesce(p_response,'')),'') is null then raise exception 'A management response is required'; end if;
 if p_ready_for_verification and nullif(btrim(coalesce(p_progress_note,'')),'') is null then raise exception 'Evidence summary is required before independent verification'; end if;
 update governance.internal_audit_findings set management_response=btrim(p_response),management_response_at=coalesce(management_response_at,now()),
  last_progress_note=nullif(btrim(p_progress_note),''),last_progress_at=case when nullif(btrim(p_progress_note),'') is null then last_progress_at else now() end,
  finding_status=case when p_ready_for_verification then 'READY_FOR_VERIFICATION' else 'IN_PROGRESS' end,
  updated_at=now()
 where internal_audit_finding_id=p_finding_id;
 insert into governance.internal_audit_action_events(internal_audit_engagement_id,internal_audit_finding_id,event_type,event_data,actor_id)
 values(v_f.internal_audit_engagement_id,p_finding_id,case when p_ready_for_verification then 'SUBMITTED_FOR_VERIFICATION' else 'MANAGEMENT_RESPONSE' end,
  jsonb_build_object('response',btrim(p_response),'progress_note',nullif(btrim(p_progress_note),'')),v_user);
end;$f$;

create or replace function public.verify_internal_audit_finding(p_finding_id uuid,p_decision varchar,p_notes text)
returns void language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_f governance.internal_audit_findings%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('audit.findings.verify',null) then raise exception 'Independent audit verification permission required' using errcode='42501'; end if;
 if p_decision is null or p_decision not in ('CLOSE','REOPEN') or nullif(btrim(p_notes),'') is null then raise exception 'A valid verification decision and notes are required'; end if;
 select * into v_f from governance.internal_audit_findings where internal_audit_finding_id=p_finding_id for update;
 if not found or v_f.created_by=v_user or v_f.action_owner_id=v_user then raise exception 'Finding verifier must be independent of the auditor and management action owner'; end if;
 if p_decision='CLOSE' and v_f.finding_status<>'READY_FOR_VERIFICATION' then raise exception 'Only findings submitted for verification can be closed'; end if;
 if p_decision='REOPEN' and v_f.finding_status not in ('READY_FOR_VERIFICATION','CLOSED','ACCEPTED_RISK') then raise exception 'Finding cannot be reopened in its current state'; end if;
 update governance.internal_audit_findings set
  finding_status=case p_decision when 'CLOSE' then 'CLOSED' else 'REOPENED' end,
  verified_by=case when p_decision='REOPEN' then null else v_user end,
  verified_at=case when p_decision='REOPEN' then null else now() end,
  verification_notes=case when p_decision='REOPEN' then null else btrim(p_notes) end,
  updated_at=now()
 where internal_audit_finding_id=p_finding_id;
 insert into governance.internal_audit_action_events(internal_audit_engagement_id,internal_audit_finding_id,event_type,event_data,actor_id)
 values(v_f.internal_audit_engagement_id,p_finding_id,
  case p_decision when 'CLOSE' then 'VERIFIED_CLOSED' else 'REOPENED' end,
  jsonb_build_object('decision',p_decision,'notes',btrim(p_notes)),v_user);
end;$f$;

create or replace function public.accept_internal_audit_finding_risk(p_finding_id uuid,p_resolution_reference varchar,p_notes text)
returns void language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_f governance.internal_audit_findings%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('audit.findings.accept_risk',null) then raise exception 'Board risk acceptance permission required' using errcode='42501'; end if;
 if nullif(btrim(p_resolution_reference),'') is null or nullif(btrim(p_notes),'') is null then raise exception 'Board resolution reference and rationale are required'; end if;
 select * into v_f from governance.internal_audit_findings where internal_audit_finding_id=p_finding_id for update;
 if not found or v_f.created_by=v_user or v_f.action_owner_id=v_user then raise exception 'Risk acceptance must be independent of the auditor and action owner'; end if;
 if v_f.finding_status not in ('OPEN','IN_PROGRESS','READY_FOR_VERIFICATION') then raise exception 'Finding cannot be accepted in its current state'; end if;
 update governance.internal_audit_findings set finding_status='ACCEPTED_RISK',verified_by=v_user,verified_at=now(),
  verification_notes='Board resolution '||btrim(p_resolution_reference)||': '||btrim(p_notes),updated_at=now()
 where internal_audit_finding_id=p_finding_id;
 insert into governance.internal_audit_action_events(internal_audit_engagement_id,internal_audit_finding_id,event_type,event_data,actor_id)
 values(v_f.internal_audit_engagement_id,p_finding_id,'ACCEPTED_RISK',
  jsonb_build_object('resolution_reference',btrim(p_resolution_reference),'notes',btrim(p_notes)),v_user);
end;$f$;

revoke all on function public.list_internal_audit_workspace() from public,anon;
revoke all on function public.create_internal_audit_engagement(varchar,varchar,varchar,text,text,varchar,date,date) from public,anon;
revoke all on function public.set_internal_audit_engagement_status(uuid,varchar,text) from public,anon;
revoke all on function public.create_internal_audit_finding(uuid,varchar,varchar,text,text,text,text,varchar,text,uuid,date) from public,anon;
revoke all on function public.respond_internal_audit_finding(uuid,text,text,boolean) from public,anon;
revoke all on function public.verify_internal_audit_finding(uuid,varchar,text) from public,anon;
revoke all on function public.accept_internal_audit_finding_risk(uuid,varchar,text) from public,anon;
grant execute on function public.list_internal_audit_workspace() to authenticated;
grant execute on function public.create_internal_audit_engagement(varchar,varchar,varchar,text,text,varchar,date,date) to authenticated;
grant execute on function public.set_internal_audit_engagement_status(uuid,varchar,text) to authenticated;
grant execute on function public.create_internal_audit_finding(uuid,varchar,varchar,text,text,text,text,varchar,text,uuid,date) to authenticated;
grant execute on function public.respond_internal_audit_finding(uuid,text,text,boolean) to authenticated;
grant execute on function public.verify_internal_audit_finding(uuid,varchar,text) to authenticated;
grant execute on function public.accept_internal_audit_finding_risk(uuid,varchar,text) to authenticated;

commit;