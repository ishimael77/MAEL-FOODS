-- MAEL FOODS | Migration 0035
-- Customer receipt settlement accounting and bank/cash reconciliation.
-- A receipt recorded in the customer subledger is not treated as bank-settled
-- until a separate settlement event is recorded and its journal is approved/posted.

alter table finance.subledger_journal_build_requests
  drop constraint if exists subledger_journal_build_requests_source_type_check;
alter table finance.subledger_journal_build_requests
  add constraint subledger_journal_build_requests_source_type_check
  check (
    (source_type='CUSTOMER_INVOICE' and event_code='INVOICE_ISSUED') or
    (source_type='CUSTOMER_PAYMENT' and event_code='PAYMENT_RECEIVED') or
    (source_type='CUSTOMER_RECEIPT_SETTLEMENT' and event_code='SETTLEMENT_POSTED') or
    (source_type='SUPPLIER_BILL' and event_code in ('BILL_APPROVED','BILL_APPROVED_GRNI')) or
    (source_type='SUPPLIER_PAYMENT' and event_code='PAYMENT_PAID') or
    (source_type='INVENTORY_MOVEMENT' and event_code='MOVEMENT_POSTED') or
    (source_type='CUSTOMER_PAYMENT_ALLOCATION' and event_code in ('ALLOCATION_POSTED','ALLOCATION_REVERSED')) or
    (source_type='SUPPLIER_PAYMENT_ALLOCATION' and event_code in ('ALLOCATION_POSTED','ALLOCATION_REVERSED')) or
    (source_type='SUPPLIER_ADVANCE_ALLOCATION' and event_code in ('ALLOCATION_POSTED','ALLOCATION_REVERSED'))
  );

create table finance.customer_receipt_settlements (
  customer_receipt_settlement_id uuid primary key default gen_random_uuid(),
  customer_payment_id uuid not null references sales.customer_payments(customer_payment_id),
  bank_account_id uuid not null references finance.bank_accounts(bank_account_id),
  settlement_reference varchar(120) not null,
  settlement_date date not null,
  settlement_amount numeric(20,4) not null check (settlement_amount > 0),
  currency_code varchar(3) not null references core.currencies(currency_code),
  settlement_status varchar(20) not null default 'RECORDED'
    check (settlement_status in ('RECORDED','JOURNAL_DRAFTED','SETTLED','VOIDED')),
  journal_id uuid references finance.journal_entries(journal_id),
  idempotency_key uuid not null unique,
  request_fingerprint text not null,
  recorded_by uuid not null references identity.profiles(user_id),
  recorded_at timestamptz not null default now(),
  voided_by uuid references identity.profiles(user_id),
  voided_at timestamptz,
  void_reason text,
  constraint uq_customer_receipt_settlement_reference
    unique(bank_account_id, settlement_reference),
  constraint ck_customer_receipt_settlement_void
    check ((settlement_status='VOIDED' and voided_at is not null and voided_by is not null and nullif(btrim(void_reason),'') is not null)
        or (settlement_status<>'VOIDED' and voided_at is null and voided_by is null))
);

create table finance.customer_receipt_settlement_events (
  event_id uuid primary key default gen_random_uuid(),
  customer_receipt_settlement_id uuid not null references finance.customer_receipt_settlements(customer_receipt_settlement_id),
  event_type varchar(40) not null,
  event_data jsonb not null default '{}'::jsonb,
  actor_id uuid not null references identity.profiles(user_id),
  occurred_at timestamptz not null default now()
);

create table finance.customer_receipt_reconciliation_matches (
  customer_receipt_reconciliation_match_id uuid primary key default gen_random_uuid(),
  reconciliation_id uuid not null references finance.bank_reconciliations(reconciliation_id),
  bank_transaction_id uuid not null references finance.bank_statement_transactions(bank_transaction_id),
  customer_receipt_settlement_id uuid not null references finance.customer_receipt_settlements(customer_receipt_settlement_id),
  matched_amount numeric(20,4) not null check (matched_amount > 0),
  idempotency_key uuid not null unique,
  match_status varchar(20) not null default 'MATCHED'
    check (match_status in ('MATCHED','REVERSED')),
  matched_by uuid not null references identity.profiles(user_id),
  matched_at timestamptz not null default now(),
  reversed_by uuid references identity.profiles(user_id),
  reversed_at timestamptz,
  reversal_reason text,
  constraint ck_customer_receipt_match_reversal
    check ((match_status='REVERSED' and reversed_by is not null and reversed_at is not null and nullif(btrim(reversal_reason),'') is not null)
        or (match_status='MATCHED' and reversed_by is null and reversed_at is null and reversal_reason is null))
);

create index ix_customer_receipt_settlements_payment
  on finance.customer_receipt_settlements(customer_payment_id, settlement_date);
create index ix_customer_receipt_matches_transaction
  on finance.customer_receipt_reconciliation_matches(bank_transaction_id)
  where match_status='MATCHED';
create index ix_customer_receipt_matches_settlement
  on finance.customer_receipt_reconciliation_matches(customer_receipt_settlement_id)
  where match_status='MATCHED';

alter table finance.customer_receipt_settlements enable row level security;
alter table finance.customer_receipt_settlement_events enable row level security;
alter table finance.customer_receipt_reconciliation_matches enable row level security;
revoke all on finance.customer_receipt_settlements, finance.customer_receipt_settlement_events,
  finance.customer_receipt_reconciliation_matches from anon, authenticated;
grant all on finance.customer_receipt_settlements, finance.customer_receipt_settlement_events,
  finance.customer_receipt_reconciliation_matches to service_role;

create or replace function finance.record_customer_receipt_settlement(
  p_customer_payment_id uuid,
  p_bank_account_id uuid,
  p_settlement_reference varchar,
  p_settlement_date date,
  p_settlement_amount numeric,
  p_idempotency_key uuid,
  p_actor_id uuid
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare
  v_payment sales.customer_payments%rowtype;
  v_account finance.bank_accounts%rowtype;
  v_existing finance.customer_receipt_settlements%rowtype;
  v_id uuid;
  v_fingerprint text;
  v_already numeric(20,4);
begin
  if p_customer_payment_id is null or p_bank_account_id is null
    or nullif(btrim(p_settlement_reference),'') is null
    or p_settlement_date is null or p_settlement_amount is null or p_settlement_amount<=0
    or p_idempotency_key is null or p_actor_id is null then
    raise exception 'Receipt, bank/cash account, reference, date, positive amount, idempotency key and actor are required';
  end if;
  if not exists(select 1 from identity.profiles where user_id=p_actor_id) then
    raise exception 'Valid actor required';
  end if;
  v_fingerprint:=md5(concat_ws('|',p_customer_payment_id,p_bank_account_id,
    p_settlement_reference,p_settlement_date,p_settlement_amount,p_actor_id));
  select * into v_existing from finance.customer_receipt_settlements
   where idempotency_key=p_idempotency_key for update;
  if found then
    if v_existing.request_fingerprint<>v_fingerprint then
      raise exception 'Idempotency key reused with different settlement data';
    end if;
    return v_existing.customer_receipt_settlement_id;
  end if;

  select * into v_payment from sales.customer_payments
   where customer_payment_id=p_customer_payment_id for update;
  if not found or v_payment.payment_status<>'RECEIVED' or v_payment.voided_at is not null then
    raise exception 'Only a received, non-voided customer receipt can be settled';
  end if;
  select * into v_account from finance.bank_accounts
   where bank_account_id=p_bank_account_id and is_active for update;
  if not found then raise exception 'Active bank/cash account required'; end if;
  if v_account.currency_code<>v_payment.currency_code then
    raise exception 'Settlement account currency must match customer receipt currency';
  end if;
  if v_account.account_kind not in ('BANK','CASH','MOBILE_MONEY') then
    raise exception 'Settlement destination must be a bank, cash or mobile-money account';
  end if;
  if not exists(select 1 from finance.ledger_books b
    where b.ledger_book_id=v_account.ledger_book_id
      and b.organisation_id=(select organisation_id from sales.customer_payments where customer_payment_id=p_customer_payment_id)
      and b.book_status='ACTIVE') then
    raise exception 'Settlement account ledger book must belong to the receipt-owning entity';
  end if;
  select coalesce(sum(settlement_amount),0) into v_already
    from finance.customer_receipt_settlements
    where customer_payment_id=p_customer_payment_id and settlement_status<>'VOIDED';
  if v_already+p_settlement_amount>v_payment.payment_amount then
    raise exception 'Cumulative receipt settlements cannot exceed the customer receipt amount';
  end if;
  insert into finance.customer_receipt_settlements(
    customer_payment_id,bank_account_id,settlement_reference,settlement_date,
    settlement_amount,currency_code,idempotency_key,request_fingerprint,recorded_by
  ) values (
    p_customer_payment_id,p_bank_account_id,p_settlement_reference,p_settlement_date,
    p_settlement_amount,v_payment.currency_code,p_idempotency_key,v_fingerprint,p_actor_id
  ) returning customer_receipt_settlement_id into v_id;
  insert into finance.customer_receipt_settlement_events(
    customer_receipt_settlement_id,event_type,event_data,actor_id
  ) values(v_id,'SETTLEMENT_RECORDED',jsonb_build_object(
    'customer_payment_id',p_customer_payment_id,'amount',p_settlement_amount,
    'currency_code',v_payment.currency_code,'bank_account_id',p_bank_account_id,
    'settlement_reference',p_settlement_reference),p_actor_id);
  return v_id;
end;
$$;

create or replace function finance.build_customer_receipt_settlement_journal_draft(
  p_customer_receipt_settlement_id uuid,
  p_journal_number varchar,
  p_exchange_rate numeric,
  p_idempotency_key uuid,
  p_actor_id uuid
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare
  v_settlement finance.customer_receipt_settlements%rowtype;
  v_payment sales.customer_payments%rowtype;
  v_account finance.bank_accounts%rowtype;
  v_receipt_event finance.customer_payment_gl_build_events%rowtype;
  v_receipt_journal finance.journal_entries%rowtype;
  v_existing finance.subledger_journal_build_requests%rowtype;
  v_journal_id uuid;
  v_fingerprint text;
  v_book_id uuid;
begin
  if p_customer_receipt_settlement_id is null or nullif(btrim(p_journal_number),'') is null
    or p_exchange_rate is null or p_exchange_rate<=0 or p_idempotency_key is null or p_actor_id is null then
    raise exception 'Settlement, journal number, positive FX rate, idempotency key and actor are required';
  end if;
  if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
  select * into v_settlement from finance.customer_receipt_settlements
    where customer_receipt_settlement_id=p_customer_receipt_settlement_id for update;
  if not found or v_settlement.settlement_status='VOIDED' then raise exception 'Active receipt settlement required'; end if;
  select * into v_payment from sales.customer_payments
    where customer_payment_id=v_settlement.customer_payment_id for update;
  select * into v_account from finance.bank_accounts
    where bank_account_id=v_settlement.bank_account_id and is_active;
  if not found then raise exception 'Active settlement account required'; end if;
  v_book_id:=v_account.ledger_book_id;
  if v_payment.payment_status<>'RECEIVED' or v_payment.voided_at is not null
    or v_payment.currency_code<>v_account.currency_code then
    raise exception 'Underlying customer receipt must remain received, valid and currency-compatible';
  end if;
  select * into v_receipt_event from finance.customer_payment_gl_build_events
    where customer_payment_id=v_payment.customer_payment_id;
  if not found then raise exception 'Customer receipt journal build event is missing'; end if;
  select * into v_receipt_journal from finance.journal_entries
    where journal_id=v_receipt_event.journal_id and journal_status='POSTED';
  if not found then raise exception 'Customer receipt journal must be posted before settlement accounting';
  end if;
  if not exists(select 1 from finance.journal_lines jl
    join finance.account_mapping_rules mr on mr.ledger_book_id=jl.ledger_book_id
      and mr.account_id=jl.account_id and mr.account_role_code='CUSTOMER_RECEIPT_CLEARING'
      and mr.mapping_status='APPROVED' and mr.effective_from<=v_receipt_journal.journal_date
      and (mr.effective_to is null or mr.effective_to>=v_receipt_journal.journal_date)
    where jl.journal_id=v_receipt_journal.journal_id and jl.original_currency_code=v_payment.currency_code
      and jl.original_debit_amount=v_payment.payment_amount) then
    raise exception 'Posted customer receipt journal does not evidence the expected clearing debit';
  end if;
  if v_receipt_journal.ledger_book_id<>v_book_id then
    raise exception 'Receipt and settlement must use the same ledger book';
  end if;
  if v_payment.currency_code=(select functional_currency_code from finance.ledger_books where ledger_book_id=v_book_id)
    and p_exchange_rate<>1 then raise exception 'Functional-currency settlement must use FX rate 1'; end if;

  v_fingerprint:=md5(concat_ws('|',v_book_id,'CUSTOMER_RECEIPT_SETTLEMENT',
    p_customer_receipt_settlement_id,'SETTLEMENT_POSTED',p_journal_number,
    v_settlement.settlement_date,v_payment.currency_code,p_exchange_rate,
    v_settlement.settlement_amount));
  select * into v_existing from finance.subledger_journal_build_requests
    where idempotency_key=p_idempotency_key for update;
  if found then
    if v_existing.request_fingerprint<>v_fingerprint then raise exception 'Idempotency key reused with different settlement journal inputs'; end if;
    return v_existing.journal_id;
  end if;
  select * into v_existing from finance.subledger_journal_build_requests
    where ledger_book_id=v_book_id and source_type='CUSTOMER_RECEIPT_SETTLEMENT'
      and source_id=p_customer_receipt_settlement_id and event_code='SETTLEMENT_POSTED' for update;
  if found then raise exception 'This receipt settlement already has a journal build request'; end if;

  v_journal_id:=finance.build_subledger_journal_draft(
    v_book_id,'CUSTOMER_RECEIPT_SETTLEMENT',p_customer_receipt_settlement_id,'SETTLEMENT_POSTED',
    p_journal_number,v_settlement.settlement_date,
    'Customer receipt settlement '||v_settlement.settlement_reference,
    v_payment.currency_code,p_exchange_rate,
    jsonb_build_array(
      jsonb_build_object('account_role_code','BANK_CASH_CONTROL',
        'description','Customer receipt settlement to '||v_account.account_name,
        'debit',v_settlement.settlement_amount),
      jsonb_build_object('account_role_code','CUSTOMER_RECEIPT_CLEARING',
        'description','Clear customer receipt clearing — '||v_payment.receipt_number,
        'credit',v_settlement.settlement_amount)
    ),p_idempotency_key,p_actor_id
  );
  update finance.customer_receipt_settlements
    set settlement_status='JOURNAL_DRAFTED',journal_id=v_journal_id
    where customer_receipt_settlement_id=p_customer_receipt_settlement_id;
  insert into finance.customer_receipt_settlement_events(
    customer_receipt_settlement_id,event_type,event_data,actor_id
  ) values(p_customer_receipt_settlement_id,'SETTLEMENT_JOURNAL_DRAFTED',
    jsonb_build_object('journal_id',v_journal_id,'ledger_book_id',v_book_id),p_actor_id);
  return v_journal_id;
end;
$$;

create or replace function finance.match_customer_receipt_settlement_to_bank_transaction(
  p_reconciliation_id uuid,
  p_customer_receipt_settlement_id uuid,
  p_bank_transaction_id uuid,
  p_matched_amount numeric,
  p_idempotency_key uuid,
  p_actor_id uuid
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare
  v_rec finance.bank_reconciliations%rowtype;
  v_account finance.bank_accounts%rowtype;
  v_txn finance.bank_statement_transactions%rowtype;
  v_import finance.bank_statement_imports%rowtype;
  v_settlement finance.customer_receipt_settlements%rowtype;
  v_payment sales.customer_payments%rowtype;
  v_journal finance.journal_entries%rowtype;
  v_existing finance.customer_receipt_reconciliation_matches%rowtype;
  v_match_id uuid;
  v_used_settlement numeric(20,4);
  v_used_transaction numeric(20,4);
begin
  if p_reconciliation_id is null or p_customer_receipt_settlement_id is null
    or p_bank_transaction_id is null or p_matched_amount is null or p_matched_amount<=0
    or p_idempotency_key is null or p_actor_id is null then
    raise exception 'Reconciliation, settlement, statement transaction, positive matched amount, idempotency key and actor are required';
  end if;
  if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
  select * into v_existing from finance.customer_receipt_reconciliation_matches
    where idempotency_key=p_idempotency_key for update;
  if found then
    if v_existing.reconciliation_id<>p_reconciliation_id
      or v_existing.customer_receipt_settlement_id<>p_customer_receipt_settlement_id
      or v_existing.bank_transaction_id<>p_bank_transaction_id
      or v_existing.matched_amount<>p_matched_amount then
      raise exception 'Idempotency key reused with different reconciliation inputs';
    end if;
    return v_existing.customer_receipt_reconciliation_match_id;
  end if;

  select * into v_rec from finance.bank_reconciliations
    where reconciliation_id=p_reconciliation_id for update;
  if not found or v_rec.reconciliation_status<>'OPEN' then raise exception 'Only an open reconciliation can accept matches'; end if;
  select * into v_account from finance.bank_accounts
    where bank_account_id=v_rec.bank_account_id and is_active for update;
  if not found then raise exception 'Active bank/cash account required'; end if;
  select * into v_txn from finance.bank_statement_transactions
    where bank_transaction_id=p_bank_transaction_id for update;
  if not found then raise exception 'Statement transaction not found'; end if;
  select * into v_import from finance.bank_statement_imports where statement_import_id=v_txn.statement_import_id;
  if not found or v_import.bank_account_id<>v_account.bank_account_id
    or v_import.import_status<>'VALIDATED'
    or v_txn.transaction_date not between v_rec.period_start and v_rec.period_end then
    raise exception 'Validated statement transaction must belong to this account and reconciliation period';
  end if;
  if v_txn.transaction_direction<>'CREDIT' or v_txn.currency_code<>v_account.currency_code then
    raise exception 'Customer receipt settlement must match an incoming credit in the account currency';
  end if;
  select * into v_settlement from finance.customer_receipt_settlements
    where customer_receipt_settlement_id=p_customer_receipt_settlement_id for update;
  if not found or v_settlement.settlement_status not in ('JOURNAL_DRAFTED','SETTLED')
    or v_settlement.bank_account_id<>v_account.bank_account_id
    or v_settlement.currency_code<>v_account.currency_code
    or v_settlement.settlement_date not between v_rec.period_start and v_rec.period_end then
    raise exception 'Journalised settlement must match this account, currency and reconciliation period';
  end if;
  select * into v_payment from sales.customer_payments
    where customer_payment_id=v_settlement.customer_payment_id;
  select * into v_journal from finance.journal_entries
    where journal_id=v_settlement.journal_id and journal_status='POSTED';
  if not found then raise exception 'Settlement journal must be posted before bank reconciliation'; end if;
  if not exists(select 1 from finance.journal_lines jl
    where jl.journal_id=v_journal.journal_id and jl.account_id=v_account.gl_account_id
      and jl.original_currency_code=v_settlement.currency_code
      and jl.original_debit_amount=v_settlement.settlement_amount) then
    raise exception 'Posted settlement journal does not debit the designated bank/cash control account for the settlement amount';
  end if;
  if p_matched_amount>v_settlement.settlement_amount then raise exception 'Match amount exceeds settlement amount'; end if;
  if p_matched_amount>v_txn.amount then raise exception 'Match amount exceeds statement transaction amount'; end if;
  select coalesce(sum(matched_amount),0) into v_used_settlement
    from finance.customer_receipt_reconciliation_matches
    where customer_receipt_settlement_id=p_customer_receipt_settlement_id and match_status='MATCHED';
  select coalesce(sum(matched_amount),0) into v_used_transaction
    from finance.customer_receipt_reconciliation_matches
    where bank_transaction_id=p_bank_transaction_id and match_status='MATCHED';
  if v_used_settlement+p_matched_amount>v_settlement.settlement_amount then
    raise exception 'Cumulative matches cannot exceed this receipt settlement';
  end if;
  if v_used_transaction+p_matched_amount>v_txn.amount then
    raise exception 'Cumulative receipt matches cannot exceed the statement credit';
  end if;
  insert into finance.customer_receipt_reconciliation_matches(
    reconciliation_id,bank_transaction_id,customer_receipt_settlement_id,
    matched_amount,idempotency_key,matched_by
  ) values(p_reconciliation_id,p_bank_transaction_id,p_customer_receipt_settlement_id,
    p_matched_amount,p_idempotency_key,p_actor_id)
  returning customer_receipt_reconciliation_match_id into v_match_id;
  if v_used_settlement+p_matched_amount=v_settlement.settlement_amount then
    update finance.customer_receipt_settlements set settlement_status='SETTLED'
      where customer_receipt_settlement_id=p_customer_receipt_settlement_id;
  end if;
  insert into finance.bank_reconciliation_events(reconciliation_id,event_type,event_data,actor_id)
  values(p_reconciliation_id,'CUSTOMER_RECEIPT_SETTLEMENT_MATCHED',
    jsonb_build_object('match_id',v_match_id,'settlement_id',p_customer_receipt_settlement_id,
      'customer_payment_id',v_payment.customer_payment_id,'bank_transaction_id',p_bank_transaction_id,
      'matched_amount',p_matched_amount,'currency_code',v_settlement.currency_code),p_actor_id);
  return v_match_id;
end;
$$;

revoke all on function finance.record_customer_receipt_settlement(uuid,uuid,varchar,date,numeric,uuid,uuid) from public, anon, authenticated;
revoke all on function finance.build_customer_receipt_settlement_journal_draft(uuid,varchar,numeric,uuid,uuid) from public, anon, authenticated;
revoke all on function finance.match_customer_receipt_settlement_to_bank_transaction(uuid,uuid,uuid,numeric,uuid,uuid) from public, anon, authenticated;
grant execute on function finance.record_customer_receipt_settlement(uuid,uuid,varchar,date,numeric,uuid,uuid) to service_role;
grant execute on function finance.build_customer_receipt_settlement_journal_draft(uuid,varchar,numeric,uuid,uuid) to service_role;
grant execute on function finance.match_customer_receipt_settlement_to_bank_transaction(uuid,uuid,uuid,numeric,uuid,uuid) to service_role;
