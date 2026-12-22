-- MAEL FOODS | Migration 0037
-- Controlled reversals for customer receipt settlement and bank reconciliation.
-- Posted journals remain immutable; corrections use linked reversal journals.

alter table finance.customer_receipt_settlements
  drop constraint if exists customer_receipt_settlements_settlement_status_check;
alter table finance.customer_receipt_settlements
  add constraint customer_receipt_settlements_settlement_status_check
  check (settlement_status in
    ('RECORDED','JOURNAL_DRAFTED','SETTLED','REVERSAL_DRAFTED','REVERSED','VOIDED'));

alter table finance.customer_receipt_settlements
  add column if not exists reversal_journal_id uuid references finance.journal_entries(journal_id),
  add column if not exists reversal_reason text,
  add column if not exists reversal_requested_by uuid references identity.profiles(user_id),
  add column if not exists reversal_requested_at timestamptz;

alter table finance.customer_receipt_reconciliation_matches
  add column if not exists reversal_idempotency_key uuid,
  add column if not exists reversal_fingerprint text;

create unique index if not exists uq_customer_receipt_match_reversal_idempotency
  on finance.customer_receipt_reconciliation_matches(reversal_idempotency_key)
  where reversal_idempotency_key is not null;

create table if not exists finance.customer_receipt_settlement_reversal_requests (
  reversal_request_id uuid primary key default gen_random_uuid(),
  customer_receipt_settlement_id uuid not null references finance.customer_receipt_settlements(customer_receipt_settlement_id),
  reversal_journal_id uuid not null references finance.journal_entries(journal_id),
  idempotency_key uuid not null unique,
  request_fingerprint text not null,
  reversal_reason text not null,
  reversal_date date not null,
  requested_by uuid not null references identity.profiles(user_id),
  requested_at timestamptz not null default now()
);

create table if not exists finance.customer_receipt_reversal_events (
  event_id uuid primary key default gen_random_uuid(),
  customer_receipt_settlement_id uuid not null references finance.customer_receipt_settlements(customer_receipt_settlement_id),
  event_type varchar(50) not null,
  event_data jsonb not null default '{}'::jsonb,
  actor_id uuid not null references identity.profiles(user_id),
  occurred_at timestamptz not null default now()
);

alter table finance.customer_receipt_settlement_reversal_requests enable row level security;
alter table finance.customer_receipt_reversal_events enable row level security;
revoke all on finance.customer_receipt_settlement_reversal_requests,
  finance.customer_receipt_reversal_events from anon,authenticated;
grant all on finance.customer_receipt_settlement_reversal_requests,
  finance.customer_receipt_reversal_events to service_role;

create or replace function finance.reverse_customer_receipt_reconciliation_match(
  p_match_id uuid,
  p_reason text,
  p_idempotency_key uuid,
  p_actor_id uuid
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare
  v_match finance.customer_receipt_reconciliation_matches%rowtype;
  v_rec finance.bank_reconciliations%rowtype;
  v_settlement finance.customer_receipt_settlements%rowtype;
  v_existing finance.customer_receipt_reconciliation_matches%rowtype;
  v_fingerprint text;
begin
  if p_match_id is null or nullif(btrim(p_reason),'') is null
    or p_idempotency_key is null or p_actor_id is null then
    raise exception 'Match, reversal reason, idempotency key and actor are required';
  end if;
  if not exists(select 1 from identity.profiles where user_id=p_actor_id) then
    raise exception 'Valid actor required';
  end if;
  v_fingerprint:=md5(concat_ws('|',p_match_id,btrim(p_reason),p_actor_id));
  select * into v_existing from finance.customer_receipt_reconciliation_matches
   where reversal_idempotency_key=p_idempotency_key for update;
  if found then
    if v_existing.customer_receipt_reconciliation_match_id<>p_match_id
      or v_existing.reversal_fingerprint<>v_fingerprint then
      raise exception 'Reversal idempotency key reused with different inputs';
    end if;
    return v_existing.customer_receipt_reconciliation_match_id;
  end if;
  select * into v_match from finance.customer_receipt_reconciliation_matches
   where customer_receipt_reconciliation_match_id=p_match_id for update;
  if not found or v_match.match_status<>'MATCHED' then
    raise exception 'Only an active customer receipt match can be reversed';
  end if;
  select * into v_rec from finance.bank_reconciliations
   where reconciliation_id=v_match.reconciliation_id for update;
  if not found or v_rec.reconciliation_status<>'OPEN' then
    raise exception 'A match can only be reversed while its bank reconciliation is OPEN';
  end if;
  select * into v_settlement from finance.customer_receipt_settlements
   where customer_receipt_settlement_id=v_match.customer_receipt_settlement_id for update;
  if not found or v_settlement.settlement_status in ('REVERSAL_DRAFTED','REVERSED','VOIDED') then
    raise exception 'Settlement is not eligible for match reversal';
  end if;
  update finance.customer_receipt_reconciliation_matches
    set match_status='REVERSED',reversed_by=p_actor_id,reversed_at=now(),
        reversal_reason=btrim(p_reason),reversal_idempotency_key=p_idempotency_key,
        reversal_fingerprint=v_fingerprint
    where customer_receipt_reconciliation_match_id=p_match_id;
  update finance.customer_receipt_settlements
    set settlement_status='JOURNAL_DRAFTED'
    where customer_receipt_settlement_id=v_settlement.customer_receipt_settlement_id
      and settlement_status='SETTLED';
  insert into finance.customer_receipt_reversal_events(
    customer_receipt_settlement_id,event_type,event_data,actor_id
  ) values(v_settlement.customer_receipt_settlement_id,'RECONCILIATION_MATCH_REVERSED',
    jsonb_build_object('match_id',p_match_id,'reconciliation_id',v_rec.reconciliation_id,
      'reason',btrim(p_reason),'matched_amount',v_match.matched_amount),p_actor_id);
  insert into finance.bank_reconciliation_events(reconciliation_id,event_type,event_data,actor_id)
  values(v_rec.reconciliation_id,'CUSTOMER_RECEIPT_MATCH_REVERSED',
    jsonb_build_object('match_id',p_match_id,'reason',btrim(p_reason),
      'matched_amount',v_match.matched_amount),p_actor_id);
  return p_match_id;
end;
$$;

create or replace function finance.request_customer_receipt_settlement_reversal(
  p_customer_receipt_settlement_id uuid,
  p_reversal_journal_number varchar,
  p_reversal_date date,
  p_reason text,
  p_idempotency_key uuid,
  p_actor_id uuid
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare
  v_settlement finance.customer_receipt_settlements%rowtype;
  v_original finance.journal_entries%rowtype;
  v_existing finance.customer_receipt_settlement_reversal_requests%rowtype;
  v_reversal_journal_id uuid;
  v_fingerprint text;
begin
  if p_customer_receipt_settlement_id is null
    or nullif(btrim(p_reversal_journal_number),'') is null
    or p_reversal_date is null or nullif(btrim(p_reason),'') is null
    or p_idempotency_key is null or p_actor_id is null then
    raise exception 'Settlement, reversal journal number/date, reason, idempotency key and actor are required';
  end if;
  if not exists(select 1 from identity.profiles where user_id=p_actor_id) then
    raise exception 'Valid actor required';
  end if;
  v_fingerprint:=md5(concat_ws('|',p_customer_receipt_settlement_id,
    btrim(p_reversal_journal_number),p_reversal_date,btrim(p_reason),p_actor_id));
  select * into v_existing from finance.customer_receipt_settlement_reversal_requests
    where idempotency_key=p_idempotency_key for update;
  if found then
    if v_existing.request_fingerprint<>v_fingerprint then
      raise exception 'Reversal idempotency key reused with different inputs';
    end if;
    return v_existing.reversal_journal_id;
  end if;
  select * into v_settlement from finance.customer_receipt_settlements
    where customer_receipt_settlement_id=p_customer_receipt_settlement_id for update;
  if not found or v_settlement.settlement_status not in ('JOURNAL_DRAFTED','SETTLED') then
    raise exception 'Only a journalised, non-reversed settlement can be reversed';
  end if;
  if exists(select 1 from finance.customer_receipt_reconciliation_matches
    where customer_receipt_settlement_id=p_customer_receipt_settlement_id
      and match_status='MATCHED') then
    raise exception 'Reverse all active bank reconciliation matches before reversing the settlement';
  end if;
  select * into v_original from finance.journal_entries
    where journal_id=v_settlement.journal_id for update;
  if not found or v_original.journal_status<>'POSTED' then
    raise exception 'Original settlement journal must be POSTED before reversal';
  end if;
  v_reversal_journal_id:=finance.create_journal_reversal(
    v_original.journal_id,btrim(p_reversal_journal_number),p_reversal_date,p_actor_id,btrim(p_reason)
  );
  insert into finance.customer_receipt_settlement_reversal_requests(
    customer_receipt_settlement_id,reversal_journal_id,idempotency_key,
    request_fingerprint,reversal_reason,reversal_date,requested_by
  ) values(p_customer_receipt_settlement_id,v_reversal_journal_id,p_idempotency_key,
    v_fingerprint,btrim(p_reason),p_reversal_date,p_actor_id);
  update finance.customer_receipt_settlements
    set settlement_status='REVERSAL_DRAFTED',reversal_journal_id=v_reversal_journal_id,
        reversal_reason=btrim(p_reason),reversal_requested_by=p_actor_id,
        reversal_requested_at=now()
    where customer_receipt_settlement_id=p_customer_receipt_settlement_id;
  insert into finance.customer_receipt_reversal_events(
    customer_receipt_settlement_id,event_type,event_data,actor_id
  ) values(p_customer_receipt_settlement_id,'SETTLEMENT_REVERSAL_JOURNAL_CREATED',
    jsonb_build_object('original_journal_id',v_original.journal_id,
      'reversal_journal_id',v_reversal_journal_id,'reason',btrim(p_reason),
      'reversal_date',p_reversal_date),p_actor_id);
  return v_reversal_journal_id;
end;
$$;

create or replace function finance.void_unjournalised_customer_receipt_settlement(
  p_customer_receipt_settlement_id uuid,
  p_reason text,
  p_actor_id uuid
) returns void
language plpgsql security definer set search_path=''
as $$
declare v_settlement finance.customer_receipt_settlements%rowtype;
begin
  if p_customer_receipt_settlement_id is null or nullif(btrim(p_reason),'') is null or p_actor_id is null then
    raise exception 'Settlement, reason and actor are required';
  end if;
  if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
  select * into v_settlement from finance.customer_receipt_settlements
    where customer_receipt_settlement_id=p_customer_receipt_settlement_id for update;
  if not found or v_settlement.settlement_status<>'RECORDED' or v_settlement.journal_id is not null then
    raise exception 'Only a recorded settlement without a journal can be voided';
  end if;
  if exists(select 1 from finance.customer_receipt_reconciliation_matches
    where customer_receipt_settlement_id=p_customer_receipt_settlement_id) then
    raise exception 'A settlement with reconciliation history cannot be voided';
  end if;
  update finance.customer_receipt_settlements
    set settlement_status='VOIDED',voided_by=p_actor_id,voided_at=now(),void_reason=btrim(p_reason)
    where customer_receipt_settlement_id=p_customer_receipt_settlement_id;
  insert into finance.customer_receipt_settlement_events(
    customer_receipt_settlement_id,event_type,event_data,actor_id
  ) values(p_customer_receipt_settlement_id,'SETTLEMENT_VOIDED',
    jsonb_build_object('reason',btrim(p_reason)),p_actor_id);
end;
$$;

create or replace function finance.finalize_customer_receipt_settlement_reversal()
returns trigger
language plpgsql security definer set search_path=''
as $$
declare v_settlement finance.customer_receipt_settlements%rowtype;
begin
  if new.journal_status='POSTED' and old.journal_status is distinct from new.journal_status
     and new.reversal_of_journal_id is not null then
    select * into v_settlement from finance.customer_receipt_settlements
      where journal_id=new.reversal_of_journal_id for update;
    if found and v_settlement.settlement_status='REVERSAL_DRAFTED'
       and v_settlement.reversal_journal_id=new.journal_id then
      update finance.customer_receipt_settlements
        set settlement_status='REVERSED'
        where customer_receipt_settlement_id=v_settlement.customer_receipt_settlement_id;
      insert into finance.customer_receipt_reversal_events(
        customer_receipt_settlement_id,event_type,event_data,actor_id
      ) values(v_settlement.customer_receipt_settlement_id,'SETTLEMENT_REVERSAL_POSTED',
        jsonb_build_object('original_journal_id',new.reversal_of_journal_id,
          'reversal_journal_id',new.journal_id),new.posted_by);
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_finalize_customer_receipt_settlement_reversal on finance.journal_entries;
create trigger trg_finalize_customer_receipt_settlement_reversal
after update of journal_status on finance.journal_entries
for each row execute function finance.finalize_customer_receipt_settlement_reversal();

revoke all on function finance.reverse_customer_receipt_reconciliation_match(uuid,text,uuid,uuid) from public,anon,authenticated;
revoke all on function finance.request_customer_receipt_settlement_reversal(uuid,varchar,date,text,uuid,uuid) from public,anon,authenticated;
revoke all on function finance.void_unjournalised_customer_receipt_settlement(uuid,text,uuid) from public,anon,authenticated;
grant execute on function finance.reverse_customer_receipt_reconciliation_match(uuid,text,uuid,uuid) to service_role;
grant execute on function finance.request_customer_receipt_settlement_reversal(uuid,varchar,date,text,uuid,uuid) to service_role;
grant execute on function finance.void_unjournalised_customer_receipt_settlement(uuid,text,uuid) to service_role;
