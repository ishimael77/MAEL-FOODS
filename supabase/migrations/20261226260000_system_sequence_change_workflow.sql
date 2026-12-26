begin;
create table if not exists core.system_sequence_change_requests(
 sequence_change_request_id uuid primary key default gen_random_uuid(),
 request_number varchar(40) not null unique,
 system_sequence_id uuid not null references core.system_sequences(system_sequence_id) on delete restrict,
 original_prefix varchar(40) not null,
 original_minimum_digits smallint not null,
 original_reset_policy varchar(12) not null,
 proposed_prefix varchar(40) not null,
 proposed_minimum_digits smallint not null check(proposed_minimum_digits between 1 and 18),
 proposed_reset_policy varchar(12) not null check(proposed_reset_policy in ('NEVER','YEARLY','MONTHLY')),
 reason text not null,
 request_status varchar(20) not null default 'PENDING' check(request_status in ('PENDING','APPROVED','REJECTED','APPLIED')),
 requested_by uuid not null references identity.profiles(user_id) on delete restrict,
 requested_at timestamptz not null default now(),
 decided_by uuid references identity.profiles(user_id) on delete restrict,
 decided_at timestamptz,
 decision_note text,
 applied_by uuid references identity.profiles(user_id) on delete restrict,
 applied_at timestamptz
);
alter table core.system_sequence_change_requests enable row level security;
revoke all on core.system_sequence_change_requests from public,anon,authenticated;

insert into identity.permissions(permission_code,permission_name,domain_code,resource_code,action_code,permission_description,is_sensitive)
values
('system.settings.sequences.read','View document numbering sequences','SYSTEM','SEQUENCES','READ','View document numbering configuration and change requests.',false),
('system.settings.sequences.propose','Propose document numbering changes','SYSTEM','SEQUENCES','PROPOSE','Propose prefix, digit width and reset policy changes without changing counters.',true),
('system.settings.sequences.approve','Approve or reject numbering changes','SYSTEM','SEQUENCES','APPROVE','Independently approve or reject numbering configuration changes.',true),
('system.settings.sequences.apply','Apply approved numbering changes','SYSTEM','SEQUENCES','APPLY','Apply approved numbering settings while preserving the next sequence value.',true)
on conflict(permission_code) do update set permission_name=excluded.permission_name,permission_description=excluded.permission_description,is_active=true,is_sensitive=excluded.is_sensitive;

create or replace function public.list_system_sequence_settings()
returns jsonb language plpgsql stable security definer set search_path=''
as $f$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not (public.has_permission('system.settings.sequences.read',null) or public.has_permission('system.settings.sequences.propose',null) or public.has_permission('system.settings.sequences.approve',null) or public.has_permission('system.settings.sequences.apply',null)) then raise exception 'Sequence settings permission required' using errcode='42501'; end if;
 return jsonb_build_object(
  'sequences',coalesce((select jsonb_agg(jsonb_build_object('system_sequence_id',s.system_sequence_id,'sequence_key',s.sequence_key,'sequence_name',s.sequence_name,'prefix',s.prefix,'next_value',s.next_value,'minimum_digits',s.minimum_digits,'reset_policy',s.reset_policy,'is_active',s.is_active) order by s.sequence_key) from core.system_sequences s),'[]'::jsonb),
  'requests',coalesce((select jsonb_agg(jsonb_build_object('sequence_change_request_id',r.sequence_change_request_id,'request_number',r.request_number,'system_sequence_id',r.system_sequence_id,'sequence_key',s.sequence_key,'sequence_name',s.sequence_name,'original_prefix',r.original_prefix,'original_minimum_digits',r.original_minimum_digits,'original_reset_policy',r.original_reset_policy,'proposed_prefix',r.proposed_prefix,'proposed_minimum_digits',r.proposed_minimum_digits,'proposed_reset_policy',r.proposed_reset_policy,'reason',r.reason,'request_status',r.request_status,'requested_by',r.requested_by,'requested_at',r.requested_at,'decided_by',r.decided_by,'decision_note',r.decision_note,'applied_by',r.applied_by,'applied_at',r.applied_at) order by r.requested_at desc) from core.system_sequence_change_requests r join core.system_sequences s on s.system_sequence_id=r.system_sequence_id),'[]'::jsonb)
 );
end;$f$;

create or replace function public.create_system_sequence_change_request(p_system_sequence_id uuid,p_prefix varchar,p_minimum_digits smallint,p_reset_policy varchar,p_reason text)
returns uuid language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_s core.system_sequences%rowtype;v_id uuid:=gen_random_uuid();v_number varchar(40);
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('system.settings.sequences.propose',null) then raise exception 'Sequence proposal permission required' using errcode='42501'; end if;
 if length(coalesce(p_prefix,''))>40 or p_minimum_digits not between 1 and 18 or p_reset_policy not in ('NEVER','YEARLY','MONTHLY') or length(btrim(coalesce(p_reason,'')))<5 then raise exception 'Prefix, digit width, reset policy and a reason are required'; end if;
 select * into v_s from core.system_sequences where system_sequence_id=p_system_sequence_id and is_active for update;
 if not found then raise exception 'Active document sequence not found'; end if;
 if exists(select 1 from core.system_sequence_change_requests r where r.system_sequence_id=p_system_sequence_id and r.request_status in ('PENDING','APPROVED')) then raise exception 'An open change request already exists for this sequence'; end if;
 v_number:='SEQREQ-'||to_char(clock_timestamp(),'YYYYMMDD')||'-'||upper(substr(replace(v_id::text,'-',''),1,8));
 insert into core.system_sequence_change_requests(sequence_change_request_id,request_number,system_sequence_id,original_prefix,original_minimum_digits,original_reset_policy,proposed_prefix,proposed_minimum_digits,proposed_reset_policy,reason,requested_by)
 values(v_id,v_number,p_system_sequence_id,v_s.prefix,v_s.minimum_digits,v_s.reset_policy,p_prefix,p_minimum_digits,p_reset_policy,btrim(p_reason),v_user);
 return v_id;
end;$f$;

create or replace function public.decide_system_sequence_change_request(p_sequence_change_request_id uuid,p_decision text,p_note text)
returns void language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_r core.system_sequence_change_requests%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('system.settings.sequences.approve',null) then raise exception 'Sequence approval permission required' using errcode='42501'; end if;
 if p_decision not in ('APPROVE','REJECT') or length(btrim(coalesce(p_note,'')))<5 then raise exception 'Decision and explanatory note are required'; end if;
 select * into v_r from core.system_sequence_change_requests where sequence_change_request_id=p_sequence_change_request_id for update;
 if not found or v_r.request_status<>'PENDING' then raise exception 'Sequence change request is not pending'; end if;
 if v_r.requested_by=v_user then raise exception 'Requester cannot approve or reject their own numbering change'; end if;
 update core.system_sequence_change_requests set request_status=case when p_decision='APPROVE' then 'APPROVED' else 'REJECTED' end,decided_by=v_user,decided_at=now(),decision_note=btrim(p_note)
 where sequence_change_request_id=p_sequence_change_request_id;
end;$f$;

create or replace function public.apply_system_sequence_change_request(p_sequence_change_request_id uuid)
returns void language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_r core.system_sequence_change_requests%rowtype;v_s core.system_sequences%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('system.settings.sequences.apply',null) then raise exception 'Sequence apply permission required' using errcode='42501'; end if;
 select * into v_r from core.system_sequence_change_requests where sequence_change_request_id=p_sequence_change_request_id for update;
 if not found or v_r.request_status<>'APPROVED' then raise exception 'Only approved numbering changes can be applied'; end if;
 if v_r.requested_by=v_user or v_r.decided_by=v_user then raise exception 'Requester and approver cannot apply the same numbering change'; end if;
 select * into v_s from core.system_sequences where system_sequence_id=v_r.system_sequence_id and is_active for update;
 if not found then raise exception 'Document sequence is no longer active'; end if;
 if v_s.prefix<>v_r.original_prefix or v_s.minimum_digits<>v_r.original_minimum_digits or v_s.reset_policy<>v_r.original_reset_policy then raise exception 'Sequence configuration changed since proposal; create a new request'; end if;
 update core.system_sequences set prefix=v_r.proposed_prefix,minimum_digits=v_r.proposed_minimum_digits,reset_policy=v_r.proposed_reset_policy,updated_at=now()
 where system_sequence_id=v_r.system_sequence_id;
 update core.system_sequence_change_requests set request_status='APPLIED',applied_by=v_user,applied_at=now()
 where sequence_change_request_id=p_sequence_change_request_id;
end;$f$;

revoke all on function public.list_system_sequence_settings() from public,anon;
revoke all on function public.create_system_sequence_change_request(uuid,varchar,smallint,varchar,text) from public,anon;
revoke all on function public.decide_system_sequence_change_request(uuid,text,text) from public,anon;
revoke all on function public.apply_system_sequence_change_request(uuid) from public,anon;
grant execute on function public.list_system_sequence_settings() to authenticated;
grant execute on function public.create_system_sequence_change_request(uuid,varchar,smallint,varchar,text) to authenticated;
grant execute on function public.decide_system_sequence_change_request(uuid,text,text) to authenticated;
grant execute on function public.apply_system_sequence_change_request(uuid) to authenticated;
commit;