-- MAEL FOODS Migration 0033: Bank/Cash Accounts and Supplier Disbursement Reconciliation
begin;

create table if not exists finance.bank_accounts (
 bank_account_id uuid primary key default gen_random_uuid(),
 ledger_book_id uuid not null references finance.ledger_books(ledger_book_id) on delete restrict,
 account_code varchar(40) not null,
 account_name varchar(160) not null,
 account_kind varchar(20) not null check (account_kind in ('BANK','CASH','MOBILE_MONEY')),
 currency_code varchar(3) not null references core.currencies(currency_code) on delete restrict,
 gl_account_id uuid not null,
 institution_name varchar(160),
 account_reference_masked varchar(80),
 is_active boolean not null default true,
 created_by uuid not null references identity.profiles(user_id) on delete restrict,
 created_at timestamptz not null default now(),
 unique(ledger_book_id,account_code),
 unique(bank_account_id,ledger_book_id),
 foreign key(gl_account_id,ledger_book_id)
  references finance.chart_of_accounts(account_id,ledger_book_id) on delete restrict
);

create table if not exists finance.bank_statement_imports (
 statement_import_id uuid primary key default gen_random_uuid(),
 bank_account_id uuid not null references finance.bank_accounts(bank_account_id) on delete restrict,
 statement_reference varchar(120) not null,
 period_start date not null,
 period_end date not null,
 opening_balance numeric(20,4) not null,
 closing_balance numeric(20,4) not null,
 source_filename text,
 file_checksum varchar(128),
 import_status varchar(20) not null default 'IMPORTED'
  check(import_status in ('IMPORTED','VALIDATED','REJECTED')),
 imported_by uuid not null references identity.profiles(user_id) on delete restrict,
 imported_at timestamptz not null default now(),
 validated_by uuid references identity.profiles(user_id) on delete restrict,
 validated_at timestamptz,
 rejection_reason text,
 check(period_end>=period_start),
 check((import_status='VALIDATED' and validated_by is not null and validated_at is not null)
    or import_status<>'VALIDATED'),
 unique(bank_account_id,statement_reference)
);

create table if not exists finance.bank_statement_transactions (
 bank_transaction_id uuid primary key default gen_random_uuid(),
 statement_import_id uuid not null references finance.bank_statement_imports(statement_import_id) on delete restrict,
 transaction_date date not null,
 value_date date,
 external_transaction_reference varchar(160),
 transaction_description text not null,
 transaction_direction varchar(10) not null check(transaction_direction in ('DEBIT','CREDIT')),
 amount numeric(20,4) not null check(amount>0),
 currency_code varchar(3) not null references core.currencies(currency_code) on delete restrict,
 running_balance numeric(20,4),
 row_fingerprint varchar(128) not null,
 created_at timestamptz not null default now(),
 unique(statement_import_id,row_fingerprint),
 unique(bank_transaction_id,statement_import_id)
);

create table if not exists finance.bank_reconciliations (
 reconciliation_id uuid primary key default gen_random_uuid(),
 bank_account_id uuid not null references finance.bank_accounts(bank_account_id) on delete restrict,
 period_start date not null,
 period_end date not null,
 opening_balance numeric(20,4) not null,
 closing_balance numeric(20,4) not null,
 reconciliation_status varchar(20) not null default 'OPEN'
  check(reconciliation_status in ('OPEN','SUBMITTED','APPROVED','REJECTED')),
 prepared_by uuid not null references identity.profiles(user_id) on delete restrict,
 prepared_at timestamptz not null default now(),
 submitted_by uuid references identity.profiles(user_id) on delete restrict,
 submitted_at timestamptz,
 approved_by uuid references identity.profiles(user_id) on delete restrict,
 approved_at timestamptz,
 rejection_reason text,
 check(period_end>=period_start),
 check((reconciliation_status='OPEN' and submitted_at is null and approved_at is null)
    or (reconciliation_status='SUBMITTED' and submitted_by is not null and submitted_at is not null and approved_at is null)
    or (reconciliation_status='APPROVED' and submitted_by is not null and approved_by is not null and submitted_at is not null and approved_at is not null)
    or (reconciliation_status='REJECTED' and rejection_reason is not null)
 )
);

create table if not exists finance.bank_reconciliation_matches (
 reconciliation_match_id uuid primary key default gen_random_uuid(),
 reconciliation_id uuid not null references finance.bank_reconciliations(reconciliation_id) on delete restrict,
 bank_transaction_id uuid not null references finance.bank_statement_transactions(bank_transaction_id) on delete restrict,
 supplier_payment_id uuid not null references finance.supplier_payments(supplier_payment_id) on delete restrict,
 matched_amount numeric(20,4) not null check(matched_amount>0),
 idempotency_key uuid not null unique,
 matched_by uuid not null references identity.profiles(user_id) on delete restrict,
 matched_at timestamptz not null default now(),
 match_status varchar(16) not null default 'MATCHED'
  check(match_status in ('MATCHED','REVERSED')),
 reversed_by uuid references identity.profiles(user_id) on delete restrict,
 reversed_at timestamptz,
 reversal_reason text,
 check((match_status='MATCHED' and reversed_by is null and reversed_at is null and reversal_reason is null)
    or (match_status='REVERSED' and reversed_by is not null and reversed_at is not null and nullif(btrim(reversal_reason),'') is not null)),
 unique(reconciliation_id,supplier_payment_id),
 unique(reconciliation_id,bank_transaction_id)
);

create table if not exists finance.bank_reconciliation_events (
 event_id uuid primary key default gen_random_uuid(),
 reconciliation_id uuid not null references finance.bank_reconciliations(reconciliation_id) on delete restrict,
 event_type varchar(40) not null,
 event_data jsonb not null default '{}'::jsonb,
 actor_id uuid not null references identity.profiles(user_id) on delete restrict,
 occurred_at timestamptz not null default now()
);

create index if not exists bank_statement_transactions_date_idx
 on finance.bank_statement_transactions(statement_import_id,transaction_date);
create index if not exists bank_reconciliation_matches_payment_idx
 on finance.bank_reconciliation_matches(supplier_payment_id,match_status);
create index if not exists bank_reconciliations_account_period_idx
 on finance.bank_reconciliations(bank_account_id,period_start,period_end);

alter table finance.bank_accounts enable row level security;
alter table finance.bank_statement_imports enable row level security;
alter table finance.bank_statement_transactions enable row level security;
alter table finance.bank_reconciliations enable row level security;
alter table finance.bank_reconciliation_matches enable row level security;
alter table finance.bank_reconciliation_events enable row level security;

revoke all on finance.bank_accounts,finance.bank_statement_imports,finance.bank_statement_transactions,
 finance.bank_reconciliations,finance.bank_reconciliation_matches,finance.bank_reconciliation_events
 from public,anon,authenticated;
grant select,insert,update on finance.bank_accounts,finance.bank_statement_imports,
 finance.bank_statement_transactions,finance.bank_reconciliations,
 finance.bank_reconciliation_matches,finance.bank_reconciliation_events to service_role;

create or replace function finance.match_supplier_payment_to_bank_transaction(
 p_reconciliation_id uuid,
 p_supplier_payment_id uuid,
 p_bank_transaction_id uuid,
 p_idempotency_key uuid,
 p_actor_id uuid
) returns uuid
language plpgsql
security definer
set search_path=''
as $$
declare
 v_rec finance.bank_reconciliations%rowtype;
 v_account finance.bank_accounts%rowtype;
 v_txn finance.bank_statement_transactions%rowtype;
 v_import finance.bank_statement_imports%rowtype;
 v_payment finance.supplier_payments%rowtype;
 v_payment_event finance.supplier_payment_gl_build_events%rowtype;
 v_journal finance.journal_entries%rowtype;
 v_amount numeric(20,4);
 v_existing finance.bank_reconciliation_matches%rowtype;
 v_match_id uuid;
 v_gl_credit numeric(20,4);
begin
 if p_reconciliation_id is null or p_supplier_payment_id is null
  or p_bank_transaction_id is null or p_idempotency_key is null or p_actor_id is null then
  raise exception 'Reconciliation, payment, bank transaction, idempotency key and actor are required';
 end if;
 if not exists(select 1 from identity.profiles where user_id=p_actor_id) then
  raise exception 'Valid actor required';
 end if;

 select * into v_rec from finance.bank_reconciliations
 where reconciliation_id=p_reconciliation_id for update;
 if not found or v_rec.reconciliation_status<>'OPEN' then
  raise exception 'Only an open reconciliation can accept matches';
 end if;
 select * into v_account from finance.bank_accounts
 where bank_account_id=v_rec.bank_account_id and is_active for update;
 if not found then raise exception 'Active bank/cash account required'; end if;

 select * into v_txn from finance.bank_statement_transactions
 where bank_transaction_id=p_bank_transaction_id for update;
 if not found then raise exception 'Bank statement transaction not found'; end if;
 select * into v_import from finance.bank_statement_imports
 where statement_import_id=v_txn.statement_import_id;
 if not found or v_import.bank_account_id<>v_account.bank_account_id
  or v_import.import_status<>'VALIDATED'
  or v_txn.transaction_date not between v_rec.period_start and v_rec.period_end then
  raise exception 'Validated statement transaction must belong to this account and reconciliation period';
 end if;
 if v_txn.transaction_direction<>'DEBIT' or v_txn.currency_code<>v_account.currency_code then
  raise exception 'Supplier disbursement must match an outgoing debit in the bank account currency';
 end if;

 select * into v_payment from finance.supplier_payments
 where supplier_payment_id=p_supplier_payment_id for update;
 if not found or v_payment.payment_status<>'PAID' or v_payment.paid_at is null
  or v_payment.paying_organisation_id is null
  or v_payment.paying_organisation_id<>(select organisation_id from finance.ledger_books where ledger_book_id=v_account.ledger_book_id)
  or v_payment.currency_code<>v_account.currency_code
  or v_payment.payment_date not between v_rec.period_start and v_rec.period_end then
  raise exception 'Executed supplier payment must match account entity, currency and reconciliation period';
 end if;

 select * into v_payment_event from finance.supplier_payment_gl_build_events
 where supplier_payment_id=p_supplier_payment_id
  and ledger_book_id=v_account.ledger_book_id;
 if not found then raise exception 'Supplier payment journal build event not found'; end if;
 select * into v_journal from finance.journal_entries
 where journal_id=v_payment_event.journal_id and journal_status='POSTED';
 if not found then raise exception 'Supplier payment journal must be posted before reconciliation'; end if;

 select coalesce(sum(jl.original_credit_amount),0) into v_gl_credit
 from finance.journal_lines jl
 join finance.account_mapping_rules mr
  on mr.ledger_book_id=jl.ledger_book_id
 and mr.account_id=jl.account_id
 and mr.account_id=v_account.gl_account_id
 and mr.account_role_code='BANK_CASH_CONTROL'
 and mr.mapping_status='APPROVED'
 and mr.effective_from<=v_journal.journal_date
 and (mr.effective_to is null or mr.effective_to>=v_journal.journal_date)
 where jl.journal_id=v_journal.journal_id
  and jl.original_currency_code=v_payment.currency_code;
 if v_gl_credit<>v_payment.payment_amount then
  raise exception 'Posted payment journal bank-control credit does not equal payment amount';
 end if;

 if v_txn.amount<>v_payment.payment_amount then
  raise exception 'Statement transaction amount must exactly equal supplier payment amount; investigate fees or split settlements separately';
 end if;
 select * into v_existing from finance.bank_reconciliation_matches
 where idempotency_key=p_idempotency_key for update;
 if found then
  if v_existing.reconciliation_id<>p_reconciliation_id
   or v_existing.supplier_payment_id<>p_supplier_payment_id
   or v_existing.bank_transaction_id<>p_bank_transaction_id
   or v_existing.matched_amount<>v_payment.payment_amount then
   raise exception 'Idempotency key reused with different reconciliation inputs';
  end if;
  return v_existing.reconciliation_match_id;
 end if;

 if exists(select 1 from finance.bank_reconciliation_matches
  where bank_transaction_id=p_bank_transaction_id and match_status='MATCHED') then
  raise exception 'Bank transaction is already matched';
 end if;
 if exists(select 1 from finance.bank_reconciliation_matches
  where supplier_payment_id=p_supplier_payment_id and match_status='MATCHED') then
  raise exception 'Supplier payment is already matched';
 end if;

 insert into finance.bank_reconciliation_matches(
  reconciliation_id,bank_transaction_id,supplier_payment_id,matched_amount,
  idempotency_key,matched_by
 ) values (
  p_reconciliation_id,p_bank_transaction_id,p_supplier_payment_id,v_payment.payment_amount,
  p_idempotency_key,p_actor_id
 ) returning reconciliation_match_id into v_match_id;

 insert into finance.bank_reconciliation_events(reconciliation_id,event_type,event_data,actor_id)
 values(p_reconciliation_id,'SUPPLIER_PAYMENT_MATCHED',
  jsonb_build_object('match_id',v_match_id,'supplier_payment_id',p_supplier_payment_id,
   'bank_transaction_id',p_bank_transaction_id,'amount',v_payment.payment_amount,
   'currency_code',v_payment.currency_code),p_actor_id);
 return v_match_id;
end;
$$;

revoke all on function finance.match_supplier_payment_to_bank_transaction(uuid,uuid,uuid,uuid,uuid)
 from public,anon,authenticated;
grant execute on function finance.match_supplier_payment_to_bank_transaction(uuid,uuid,uuid,uuid,uuid)
 to service_role;

commit;