-- MAEL FOODS Migration 0034: Reconciliation Exceptions, Submission and Approval
begin;

create table if not exists finance.bank_reconciliation_exceptions (
 exception_id uuid primary key default gen_random_uuid(),
 reconciliation_id uuid not null references finance.bank_reconciliations(reconciliation_id) on delete restrict,
 bank_transaction_id uuid not null references finance.bank_statement_transactions(bank_transaction_id) on delete restrict,
 exception_category varchar(32) not null check(exception_category in
  ('BANK_CHARGE','CUSTOMER_RECEIPT','CASH_DEPOSIT','TRANSFER','UNIDENTIFIED_DEBIT',
   'UNIDENTIFIED_CREDIT','DUPLICATE_STATEMENT_LINE','TIMING_DIFFERENCE','OTHER')),
 exception_description text not null,
 resolution_status varchar(16) not null default 'OPEN'
  check(resolution_status in ('OPEN','RESOLVED','REOPENED')),
 resolution_method varchar(32) check(resolution_method in
  ('POSTED_JOURNAL','CONFIRMED_DUPLICATE','TIMING_ITEM','EXTERNAL_CONFIRMATION','OTHER')),
 resolution_reference text,
 resolved_by uuid references identity.profiles(user_id) on delete restrict,
 resolved_at timestamptz,
 created_by uuid not null references identity.profiles(user_id) on delete restrict,
 created_at timestamptz not null default now(),
 check((resolution_status='RESOLVED' and resolution_method is not null
   and nullif(btrim(resolution_reference),'') is not null
   and resolved_by is not null and resolved_at is not null)
  or (resolution_status<>'RESOLVED' and resolved_by is null and resolved_at is null)),
 unique(reconciliation_id,bank_transaction_id)
);

create table if not exists finance.bank_reconciliation_approval_events (
 approval_event_id uuid primary key default gen_random_uuid(),
 reconciliation_id uuid not null references finance.bank_reconciliations(reconciliation_id) on delete restrict,
 event_type varchar(24) not null check(event_type in ('SUBMITTED','APPROVED','REJECTED','REOPENED')),
 event_data jsonb not null default '{}'::jsonb,
 actor_id uuid not null references identity.profiles(user_id) on delete restrict,
 occurred_at timestamptz not null default now()
);

alter table finance.bank_reconciliation_exceptions enable row level security;
alter table finance.bank_reconciliation_approval_events enable row level security;
revoke all on finance.bank_reconciliation_exceptions,finance.bank_reconciliation_approval_events
 from public,anon,authenticated;
grant select,insert,update on finance.bank_reconciliation_exceptions,
 finance.bank_reconciliation_approval_events to service_role;

create or replace view finance.bank_reconciliation_exception_register as
select e.*,t.transaction_date,t.transaction_description,t.transaction_direction,t.amount,t.currency_code
from finance.bank_reconciliation_exceptions e
join finance.bank_statement_transactions t using(bank_transaction_id);

create or replace view finance.bank_reconciliation_unmatched_statement_lines as
select r.reconciliation_id,t.bank_transaction_id,t.transaction_date,t.transaction_description,
 t.transaction_direction,t.amount,t.currency_code
from finance.bank_reconciliations r
join finance.bank_accounts a on a.bank_account_id=r.bank_account_id
join finance.bank_statement_imports i on i.bank_account_id=a.bank_account_id
 and i.import_status='VALIDATED'
 and i.period_start<=r.period_end and i.period_end>=r.period_start
join finance.bank_statement_transactions t on t.statement_import_id=i.statement_import_id
 and t.transaction_date between r.period_start and r.period_end
where not exists(select 1 from finance.bank_reconciliation_matches m
 where m.reconciliation_id=r.reconciliation_id and m.bank_transaction_id=t.bank_transaction_id
  and m.match_status='MATCHED')
and not exists(select 1 from finance.bank_reconciliation_exceptions e
 where e.reconciliation_id=r.reconciliation_id and e.bank_transaction_id=t.bank_transaction_id
  and e.resolution_status='RESOLVED');

create or replace function finance.record_bank_reconciliation_exception(
 p_reconciliation_id uuid,p_bank_transaction_id uuid,p_category varchar,
 p_description text,p_actor_id uuid
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare v_rec finance.bank_reconciliations%rowtype; v_txn finance.bank_statement_transactions%rowtype; v_id uuid;
begin
 if p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id)
  or nullif(btrim(p_description),'') is null then raise exception 'Valid actor and description required'; end if;
 select * into v_rec from finance.bank_reconciliations where reconciliation_id=p_reconciliation_id for update;
 if not found or v_rec.reconciliation_status<>'OPEN' then raise exception 'Reconciliation must be open'; end if;
 select * into v_txn from finance.bank_statement_transactions where bank_transaction_id=p_bank_transaction_id;
 if not found or v_txn.transaction_date not between v_rec.period_start and v_rec.period_end then
  raise exception 'Statement transaction must fall within reconciliation period'; end if;
 if exists(select 1 from finance.bank_reconciliation_matches where reconciliation_id=p_reconciliation_id
  and bank_transaction_id=p_bank_transaction_id and match_status='MATCHED') then
  raise exception 'A matched transaction cannot also be an exception'; end if;
 insert into finance.bank_reconciliation_exceptions(reconciliation_id,bank_transaction_id,
  exception_category,exception_description,created_by)
 values(p_reconciliation_id,p_bank_transaction_id,p_category,p_description,p_actor_id)
 on conflict(reconciliation_id,bank_transaction_id) do update
 set exception_category=excluded.exception_category,exception_description=excluded.exception_description,
  resolution_status='OPEN',resolution_method=null,resolution_reference=null,resolved_by=null,resolved_at=null
 returning exception_id into v_id;
 insert into finance.bank_reconciliation_events(reconciliation_id,event_type,event_data,actor_id)
 values(p_reconciliation_id,'EXCEPTION_RECORDED',jsonb_build_object('exception_id',v_id,
  'bank_transaction_id',p_bank_transaction_id,'category',p_category),p_actor_id);
 return v_id;
end;
$$;

create or replace function finance.resolve_bank_reconciliation_exception(
 p_exception_id uuid,p_resolution_method varchar,p_resolution_reference text,p_actor_id uuid
) returns void
language plpgsql security definer set search_path=''
as $$
declare v_exc finance.bank_reconciliation_exceptions%rowtype; v_rec finance.bank_reconciliations%rowtype;
begin
 if p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id)
  or nullif(btrim(p_resolution_reference),'') is null then raise exception 'Valid actor and evidence reference required'; end if;
 select * into v_exc from finance.bank_reconciliation_exceptions where exception_id=p_exception_id for update;
 if not found then raise exception 'Exception not found'; end if;
 select * into v_rec from finance.bank_reconciliations where reconciliation_id=v_exc.reconciliation_id for update;
 if v_rec.reconciliation_status<>'OPEN' then raise exception 'Only open reconciliations can resolve exceptions'; end if;
 if p_resolution_method not in ('POSTED_JOURNAL','CONFIRMED_DUPLICATE','TIMING_ITEM','EXTERNAL_CONFIRMATION','OTHER')
 then raise exception 'Unsupported resolution method'; end if;
 if p_resolution_method='POSTED_JOURNAL' and not exists(
  select 1 from finance.journal_entries j where j.journal_id::text=p_resolution_reference
   and j.journal_status='POSTED') then raise exception 'Reference must identify a posted journal'; end if;
 update finance.bank_reconciliation_exceptions set resolution_status='RESOLVED',
  resolution_method=p_resolution_method,resolution_reference=p_resolution_reference,
  resolved_by=p_actor_id,resolved_at=now()
 where exception_id=p_exception_id;
 insert into finance.bank_reconciliation_events(reconciliation_id,event_type,event_data,actor_id)
 values(v_exc.reconciliation_id,'EXCEPTION_RESOLVED',jsonb_build_object('exception_id',p_exception_id,
  'method',p_resolution_method,'reference',p_resolution_reference),p_actor_id);
end;
$$;

create or replace function finance.submit_bank_reconciliation(p_reconciliation_id uuid,p_actor_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
declare v_rec finance.bank_reconciliations%rowtype; v_account finance.bank_accounts%rowtype;
 v_txn_count bigint; v_unaccounted bigint; v_net numeric(20,4); v_open numeric(20,4); v_close numeric(20,4);
begin
 if p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id)
 then raise exception 'Valid actor required'; end if;
 select * into v_rec from finance.bank_reconciliations where reconciliation_id=p_reconciliation_id for update;
 if not found or v_rec.reconciliation_status<>'OPEN' then raise exception 'Only open reconciliations can be submitted'; end if;
 if v_rec.prepared_by=p_actor_id then raise exception 'Preparer cannot submit own reconciliation'; end if;
 select * into v_account from finance.bank_accounts where bank_account_id=v_rec.bank_account_id;
 if not found then raise exception 'Bank account not found'; end if;
 if exists(select 1 from finance.bank_statement_imports i where i.bank_account_id=v_account.bank_account_id
  and i.period_start<=v_rec.period_end and i.period_end>=v_rec.period_start and i.import_status<>'VALIDATED')
 then raise exception 'All overlapping statement imports must be validated or excluded'; end if;
 select count(*),coalesce(sum(case when t.transaction_direction='CREDIT' then t.amount else -t.amount end),0),
  min(i.opening_balance),max(i.closing_balance)
 into v_txn_count,v_net,v_open,v_close
 from finance.bank_statement_imports i join finance.bank_statement_transactions t using(statement_import_id)
 where i.bank_account_id=v_account.bank_account_id and i.import_status='VALIDATED'
  and i.period_start<=v_rec.period_end and i.period_end>=v_rec.period_start
  and t.transaction_date between v_rec.period_start and v_rec.period_end;
 if v_txn_count=0 then raise exception 'Validated statement transactions are required'; end if;
 if v_open is distinct from v_rec.opening_balance or v_close is distinct from v_rec.closing_balance then
  raise exception 'Reconciliation opening/closing balances must agree with imported statement balances'; end if;
 if round(v_rec.opening_balance+v_net,4)<>round(v_rec.closing_balance,4) then
  raise exception 'Statement transaction totals do not reconcile to closing balance'; end if;
 select count(*) into v_unaccounted from finance.bank_reconciliation_unmatched_statement_lines
 where reconciliation_id=p_reconciliation_id;
 if v_unaccounted>0 then raise exception 'All statement lines must be matched or have a documented resolved exception'; end if;
 update finance.bank_reconciliations set reconciliation_status='SUBMITTED',
  submitted_by=p_actor_id,submitted_at=now() where reconciliation_id=p_reconciliation_id;
 insert into finance.bank_reconciliation_approval_events(reconciliation_id,event_type,event_data,actor_id)
 values(p_reconciliation_id,'SUBMITTED',jsonb_build_object('statement_lines',v_txn_count,
  'net_movement',v_net,'unaccounted_lines',v_unaccounted),p_actor_id);
end;
$$;

create or replace function finance.approve_bank_reconciliation(p_reconciliation_id uuid,p_actor_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
declare v_rec finance.bank_reconciliations%rowtype; v_unaccounted bigint;
begin
 if p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id)
 then raise exception 'Valid actor required'; end if;
 select * into v_rec from finance.bank_reconciliations where reconciliation_id=p_reconciliation_id for update;
 if not found or v_rec.reconciliation_status<>'SUBMITTED' then raise exception 'Only submitted reconciliations can be approved'; end if;
 if v_rec.prepared_by=p_actor_id or v_rec.submitted_by=p_actor_id then
  raise exception 'Preparer and submitter cannot approve this reconciliation'; end if;
 select count(*) into v_unaccounted from finance.bank_reconciliation_unmatched_statement_lines
 where reconciliation_id=p_reconciliation_id;
 if v_unaccounted>0 then raise exception 'Unaccounted statement lines prevent approval'; end if;
 update finance.bank_reconciliations set reconciliation_status='APPROVED',
  approved_by=p_actor_id,approved_at=now() where reconciliation_id=p_reconciliation_id;
 insert into finance.bank_reconciliation_approval_events(reconciliation_id,event_type,event_data,actor_id)
 values(p_reconciliation_id,'APPROVED',jsonb_build_object('approved_by',p_actor_id),p_actor_id);
end;
$$;

create or replace function finance.reject_bank_reconciliation(
 p_reconciliation_id uuid,p_actor_id uuid,p_reason text
) returns void language plpgsql security definer set search_path=''
as $$
declare v_rec finance.bank_reconciliations%rowtype;
begin
 if p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id)
  or nullif(btrim(p_reason),'') is null then raise exception 'Valid actor and rejection reason required'; end if;
 select * into v_rec from finance.bank_reconciliations where reconciliation_id=p_reconciliation_id for update;
 if not found or v_rec.reconciliation_status<>'SUBMITTED' then raise exception 'Only submitted reconciliations can be rejected'; end if;
 if v_rec.prepared_by=p_actor_id or v_rec.submitted_by=p_actor_id then raise exception 'Preparer/submitter cannot reject own reconciliation'; end if;
 update finance.bank_reconciliations set reconciliation_status='REJECTED',rejection_reason=p_reason
 where reconciliation_id=p_reconciliation_id;
 insert into finance.bank_reconciliation_approval_events(reconciliation_id,event_type,event_data,actor_id)
 values(p_reconciliation_id,'REJECTED',jsonb_build_object('reason',p_reason),p_actor_id);
end;
$$;

revoke all on function finance.record_bank_reconciliation_exception(uuid,uuid,varchar,text,uuid),
 finance.resolve_bank_reconciliation_exception(uuid,varchar,text,uuid),
 finance.submit_bank_reconciliation(uuid,uuid),finance.approve_bank_reconciliation(uuid,uuid),
 finance.reject_bank_reconciliation(uuid,uuid,text) from public,anon,authenticated;
grant execute on function finance.record_bank_reconciliation_exception(uuid,uuid,varchar,text,uuid),
 finance.resolve_bank_reconciliation_exception(uuid,varchar,text,uuid),
 finance.submit_bank_reconciliation(uuid,uuid),finance.approve_bank_reconciliation(uuid,uuid),
 finance.reject_bank_reconciliation(uuid,uuid,text) to service_role;

commit;