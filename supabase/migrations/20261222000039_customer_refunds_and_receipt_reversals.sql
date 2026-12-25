-- MAEL FOODS | Migration 0039
-- Customer refunds and controlled reversal of posted customer receipts.
-- Refunds consume only unallocated customer advances. Posted journals are never edited.

insert into finance.account_mapping_roles(
  account_role_code,account_role_name,expected_account_type,role_description,is_active
) values(
  'CUSTOMER_REFUNDS_PAYABLE','Customer Refunds Payable','LIABILITY',
  'Liability recognised when a customer refund is approved and awaiting disbursement.',true
) on conflict(account_role_code) do update
set account_role_name=excluded.account_role_name,
    expected_account_type=excluded.expected_account_type,
    role_description=excluded.role_description,
    is_active=true;

alter table finance.subledger_journal_build_requests
  drop constraint if exists subledger_journal_build_requests_source_type_check;
alter table finance.subledger_journal_build_requests
  add constraint subledger_journal_build_requests_source_type_check
  check (
    (source_type='CUSTOMER_INVOICE' and event_code='INVOICE_ISSUED') or
    (source_type='CUSTOMER_PAYMENT' and event_code in ('PAYMENT_RECEIVED','PAYMENT_REVERSED')) or
    (source_type='CUSTOMER_RECEIPT_SETTLEMENT' and event_code='SETTLEMENT_POSTED') or
    (source_type='CUSTOMER_REFUND' and event_code='REFUND_APPROVED') or
    (source_type='CUSTOMER_REFUND_DISBURSEMENT' and event_code='DISBURSEMENT_POSTED') or
    (source_type='SUPPLIER_BILL' and event_code in ('BILL_APPROVED','BILL_APPROVED_GRNI')) or
    (source_type='SUPPLIER_PAYMENT' and event_code='PAYMENT_PAID') or
    (source_type='INVENTORY_MOVEMENT' and event_code='MOVEMENT_POSTED') or
    (source_type='CUSTOMER_PAYMENT_ALLOCATION' and event_code in ('ALLOCATION_POSTED','ALLOCATION_REVERSED')) or
    (source_type='SUPPLIER_PAYMENT_ALLOCATION' and event_code in ('ALLOCATION_POSTED','ALLOCATION_REVERSED')) or
    (source_type='SUPPLIER_ADVANCE_ALLOCATION' and event_code in ('ALLOCATION_POSTED','ALLOCATION_REVERSED'))
  );

create table finance.customer_refunds (
  customer_refund_id uuid primary key default gen_random_uuid(),
  refund_number varchar(80) not null unique,
  customer_payment_id uuid not null references sales.customer_payments(customer_payment_id),
  bank_account_id uuid not null references finance.bank_accounts(bank_account_id),
  refund_amount numeric(20,4) not null check(refund_amount>0),
  currency_code varchar(3) not null references core.currencies(currency_code),
  refund_reason text not null,
  refund_status varchar(24) not null default 'REQUESTED'
    check(refund_status in ('REQUESTED','APPROVED','JOURNAL_DRAFTED','PAYOUT_DRAFTED','PAID','REJECTED','VOIDED')),
  refund_date date not null,
  refund_journal_id uuid references finance.journal_entries(journal_id),
  disbursement_journal_id uuid references finance.journal_entries(journal_id),
  request_idempotency_key uuid not null unique,
  request_fingerprint text not null,
  requested_by uuid not null references identity.profiles(user_id),
  requested_at timestamptz not null default now(),
  approved_by uuid references identity.profiles(user_id),
  approved_at timestamptz,
  rejected_by uuid references identity.profiles(user_id),
  rejected_at timestamptz,
  rejection_reason text,
  voided_by uuid references identity.profiles(user_id),
  voided_at timestamptz,
  void_reason text,
  constraint uq_customer_refund_payment_number unique(customer_payment_id,refund_number),
  constraint ck_customer_refund_approval
    check ((refund_status in ('APPROVED','JOURNAL_DRAFTED','PAYOUT_DRAFTED','PAID')
       and approved_by is not null and approved_at is not null)
       or refund_status not in ('APPROVED','JOURNAL_DRAFTED','PAYOUT_DRAFTED','PAID')),
  constraint ck_customer_refund_rejection
    check ((refund_status='REJECTED' and rejected_by is not null and rejected_at is not null
       and nullif(btrim(rejection_reason),'') is not null)
       or (refund_status<>'REJECTED' and rejected_by is null and rejected_at is null)),
  constraint ck_customer_refund_void
    check ((refund_status='VOIDED' and voided_by is not null and voided_at is not null
       and nullif(btrim(void_reason),'') is not null)
       or (refund_status<>'VOIDED' and voided_by is null and voided_at is null))
);

create table finance.customer_refund_events (
  event_id uuid primary key default gen_random_uuid(),
  customer_refund_id uuid not null references finance.customer_refunds(customer_refund_id),
  event_type varchar(50) not null,
  event_data jsonb not null default '{}'::jsonb,
  actor_id uuid not null references identity.profiles(user_id),
  occurred_at timestamptz not null default now()
);

create table finance.customer_payment_reversal_requests (
  reversal_request_id uuid primary key default gen_random_uuid(),
  customer_payment_id uuid not null references sales.customer_payments(customer_payment_id),
  original_journal_id uuid not null references finance.journal_entries(journal_id),
  reversal_journal_id uuid not null references finance.journal_entries(journal_id),
  idempotency_key uuid not null unique,
  request_fingerprint text not null,
  reversal_number varchar(80) not null unique,
  reversal_date date not null,
  reversal_reason text not null,
  requested_by uuid not null references identity.profiles(user_id),
  requested_at timestamptz not null default now(),
  constraint uq_customer_payment_reversal unique(customer_payment_id)
);

create table finance.customer_payment_reversal_events (
  event_id uuid primary key default gen_random_uuid(),
  customer_payment_id uuid not null references sales.customer_payments(customer_payment_id),
  event_type varchar(50) not null,
  event_data jsonb not null default '{}'::jsonb,
  actor_id uuid not null references identity.profiles(user_id),
  occurred_at timestamptz not null default now()
);

create index ix_customer_refunds_payment_status
  on finance.customer_refunds(customer_payment_id,refund_status);
create index ix_customer_refunds_bank_account
  on finance.customer_refunds(bank_account_id,refund_date);

alter table finance.customer_refunds enable row level security;
alter table finance.customer_refund_events enable row level security;
alter table finance.customer_payment_reversal_requests enable row level security;
alter table finance.customer_payment_reversal_events enable row level security;
revoke all on finance.customer_refunds,finance.customer_refund_events,
  finance.customer_payment_reversal_requests,finance.customer_payment_reversal_events
  from anon,authenticated;
grant all on finance.customer_refunds,finance.customer_refund_events,
  finance.customer_payment_reversal_requests,finance.customer_payment_reversal_events
  to service_role;

create or replace function finance.request_customer_refund(
  p_refund_number varchar,
  p_customer_payment_id uuid,
  p_bank_account_id uuid,
  p_refund_amount numeric,
  p_refund_date date,
  p_refund_reason text,
  p_idempotency_key uuid,
  p_actor_id uuid
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare
  v_payment sales.customer_payments%rowtype;
  v_account finance.bank_accounts%rowtype;
  v_existing finance.customer_refunds%rowtype;
  v_receipt_request finance.subledger_journal_build_requests%rowtype;
  v_receipt_journal finance.journal_entries%rowtype;
  v_allocated numeric(20,4);
  v_refund_reserved numeric(20,4);
  v_fingerprint text;
  v_id uuid;
begin
  if nullif(btrim(p_refund_number),'') is null or p_customer_payment_id is null
    or p_bank_account_id is null or p_refund_amount is null or p_refund_amount<=0
    or p_refund_date is null or nullif(btrim(p_refund_reason),'') is null
    or p_idempotency_key is null or p_actor_id is null then
    raise exception 'Refund number, receipt, payout account, positive amount, date, reason, idempotency key and actor are required';
  end if;
  if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
  v_fingerprint:=md5(concat_ws('|',btrim(p_refund_number),p_customer_payment_id,
    p_bank_account_id,p_refund_amount,p_refund_date,btrim(p_refund_reason),p_actor_id));
  select * into v_existing from finance.customer_refunds
    where request_idempotency_key=p_idempotency_key for update;
  if found then
    if v_existing.request_fingerprint<>v_fingerprint then raise exception 'Idempotency key reused with different refund inputs'; end if;
    return v_existing.customer_refund_id;
  end if;
  select * into v_payment from sales.customer_payments
    where customer_payment_id=p_customer_payment_id for update;
  if not found or v_payment.payment_status<>'RECEIVED' or v_payment.voided_at is not null then
    raise exception 'Refund requires a received, non-voided customer receipt';
  end if;
  select * into v_account from finance.bank_accounts
    where bank_account_id=p_bank_account_id and is_active for update;
  if not found or v_account.currency_code<>v_payment.currency_code
    or v_account.account_kind not in ('BANK','CASH','MOBILE_MONEY') then
    raise exception 'Active payout account in the receipt currency is required';
  end if;
  if not exists(select 1 from finance.ledger_books b
    where b.ledger_book_id=v_account.ledger_book_id
      and b.organisation_id=v_payment.organisation_id and b.book_status='ACTIVE') then
    raise exception 'Payout account ledger book must belong to the customer receipt entity';
  end if;
  select * into v_receipt_request from finance.subledger_journal_build_requests
    where source_type='CUSTOMER_PAYMENT' and source_id=p_customer_payment_id
      and event_code='PAYMENT_RECEIVED' and ledger_book_id=v_account.ledger_book_id;
  if not found then raise exception 'Customer receipt journal build request is missing'; end if;
  select * into v_receipt_journal from finance.journal_entries
    where journal_id=v_receipt_request.journal_id and journal_status='POSTED';
  if not found then raise exception 'Customer receipt journal must be posted before a refund can be requested'; end if;

  select coalesce(sum(allocated_amount),0) into v_allocated
    from sales.customer_payment_allocations
    where customer_payment_id=p_customer_payment_id and allocation_status='ACTIVE';
  select coalesce(sum(refund_amount),0) into v_refund_reserved
    from finance.customer_refunds
    where customer_payment_id=p_customer_payment_id
      and refund_status not in ('REJECTED','VOIDED');
  if v_allocated+v_refund_reserved+p_refund_amount>v_payment.payment_amount then
    raise exception 'Refund exceeds the unallocated, unrefunded customer advance. Reverse invoice allocations first if a refund is due.';
  end if;
  insert into finance.customer_refunds(
    refund_number,customer_payment_id,bank_account_id,refund_amount,currency_code,
    refund_reason,refund_date,request_idempotency_key,request_fingerprint,requested_by
  ) values(
    btrim(p_refund_number),p_customer_payment_id,p_bank_account_id,p_refund_amount,
    v_payment.currency_code,btrim(p_refund_reason),p_refund_date,
    p_idempotency_key,v_fingerprint,p_actor_id
  ) returning customer_refund_id into v_id;
  insert into finance.customer_refund_events(customer_refund_id,event_type,event_data,actor_id)
  values(v_id,'REFUND_REQUESTED',jsonb_build_object('receipt_number',v_payment.receipt_number,
    'amount',p_refund_amount,'currency_code',v_payment.currency_code,
    'reason',btrim(p_refund_reason)),p_actor_id);
  return v_id;
end;
$$;

create or replace function finance.approve_customer_refund(
  p_customer_refund_id uuid,
  p_actor_id uuid
) returns void
language plpgsql security definer set search_path=''
as $$
declare
  v_refund finance.customer_refunds%rowtype;
  v_payment sales.customer_payments%rowtype;
  v_allocated numeric(20,4);
  v_other_refunds numeric(20,4);
begin
  if p_customer_refund_id is null or p_actor_id is null then raise exception 'Refund and approver are required'; end if;
  if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid approver required'; end if;
  select * into v_refund from finance.customer_refunds
    where customer_refund_id=p_customer_refund_id for update;
  if not found or v_refund.refund_status<>'REQUESTED' then raise exception 'Only a requested refund can be approved'; end if;
  if v_refund.requested_by=p_actor_id then raise exception 'Refund requester cannot approve their own refund'; end if;
  select * into v_payment from sales.customer_payments
    where customer_payment_id=v_refund.customer_payment_id for update;
  if v_payment.payment_status<>'RECEIVED' or v_payment.voided_at is not null then
    raise exception 'Underlying receipt is no longer eligible for refund';
  end if;
  select coalesce(sum(allocated_amount),0) into v_allocated
    from sales.customer_payment_allocations
    where customer_payment_id=v_payment.customer_payment_id and allocation_status='ACTIVE';
  select coalesce(sum(refund_amount),0) into v_other_refunds
    from finance.customer_refunds
    where customer_payment_id=v_payment.customer_payment_id
      and customer_refund_id<>p_customer_refund_id
      and refund_status not in ('REJECTED','VOIDED');
  if v_allocated+v_other_refunds+v_refund.refund_amount>v_payment.payment_amount then
    raise exception 'Refund availability changed; available unallocated receipt balance is insufficient';
  end if;
  update finance.customer_refunds set refund_status='APPROVED',
    approved_by=p_actor_id,approved_at=now()
    where customer_refund_id=p_customer_refund_id;
  insert into finance.customer_refund_events(customer_refund_id,event_type,event_data,actor_id)
  values(p_customer_refund_id,'REFUND_APPROVED',
    jsonb_build_object('amount',v_refund.refund_amount,'approver',p_actor_id),p_actor_id);
end;
$$;

create or replace function finance.build_customer_refund_journal_draft(
  p_customer_refund_id uuid,
  p_journal_number varchar,
  p_exchange_rate numeric,
  p_idempotency_key uuid,
  p_actor_id uuid
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare
  v_refund finance.customer_refunds%rowtype;
  v_payment sales.customer_payments%rowtype;
  v_account finance.bank_accounts%rowtype;
  v_journal_id uuid;
begin
  if p_customer_refund_id is null or nullif(btrim(p_journal_number),'') is null
    or p_exchange_rate is null or p_exchange_rate<=0 or p_idempotency_key is null or p_actor_id is null then
    raise exception 'Refund, journal number, positive FX, idempotency key and actor are required';
  end if;
  if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
  select * into v_refund from finance.customer_refunds
    where customer_refund_id=p_customer_refund_id for update;
  if not found or v_refund.refund_status not in ('APPROVED','JOURNAL_DRAFTED') then
    raise exception 'Approved refund required before journal drafting';
  end if;
  select * into v_payment from sales.customer_payments
    where customer_payment_id=v_refund.customer_payment_id;
  select * into v_account from finance.bank_accounts
    where bank_account_id=v_refund.bank_account_id and is_active;
  if not found or v_account.currency_code<>v_refund.currency_code then raise exception 'Refund payout account is unavailable'; end if;
  if v_payment.payment_status<>'RECEIVED' then raise exception 'Underlying receipt must remain received'; end if;
  v_journal_id:=finance.build_subledger_journal_draft(
    v_account.ledger_book_id,'CUSTOMER_REFUND',p_customer_refund_id,'REFUND_APPROVED',
    p_journal_number,v_refund.refund_date,'Approved customer refund '||v_refund.refund_number,
    v_refund.currency_code,p_exchange_rate,
    jsonb_build_array(
      jsonb_build_object('account_role_code','CUSTOMER_ADVANCES',
        'description','Release customer advance for refund '||v_refund.refund_number,
        'debit',v_refund.refund_amount),
      jsonb_build_object('account_role_code','CUSTOMER_REFUNDS_PAYABLE',
        'description','Customer refund payable '||v_refund.refund_number,
        'credit',v_refund.refund_amount)
    ),p_idempotency_key,p_actor_id
  );
  update finance.customer_refunds set refund_status='JOURNAL_DRAFTED',refund_journal_id=v_journal_id
    where customer_refund_id=p_customer_refund_id;
  insert into finance.customer_refund_events(customer_refund_id,event_type,event_data,actor_id)
  values(p_customer_refund_id,'REFUND_JOURNAL_DRAFTED',jsonb_build_object('journal_id',v_journal_id),p_actor_id);
  return v_journal_id;
end;
$$;

create or replace function finance.build_customer_refund_disbursement_journal_draft(
  p_customer_refund_id uuid,
  p_journal_number varchar,
  p_exchange_rate numeric,
  p_idempotency_key uuid,
  p_actor_id uuid
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare
  v_refund finance.customer_refunds%rowtype;
  v_account finance.bank_accounts%rowtype;
  v_refund_journal finance.journal_entries%rowtype;
  v_journal_id uuid;
begin
  if p_customer_refund_id is null or nullif(btrim(p_journal_number),'') is null
    or p_exchange_rate is null or p_exchange_rate<=0 or p_idempotency_key is null or p_actor_id is null then
    raise exception 'Refund, journal number, positive FX, idempotency key and actor are required';
  end if;
  if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
  select * into v_refund from finance.customer_refunds
    where customer_refund_id=p_customer_refund_id for update;
  if not found or v_refund.refund_status not in ('JOURNAL_DRAFTED','PAYOUT_DRAFTED') then
    raise exception 'Refund journal must be drafted before disbursement journal';
  end if;
  select * into v_account from finance.bank_accounts
    where bank_account_id=v_refund.bank_account_id and is_active;
  if not found then raise exception 'Active payout account required'; end if;
  select * into v_refund_journal from finance.journal_entries
    where journal_id=v_refund.refund_journal_id and journal_status='POSTED';
  if not found then raise exception 'Refund payable journal must be posted before payout accounting'; end if;
  v_journal_id:=finance.build_subledger_journal_draft(
    v_account.ledger_book_id,'CUSTOMER_REFUND_DISBURSEMENT',p_customer_refund_id,'DISBURSEMENT_POSTED',
    p_journal_number,v_refund.refund_date,'Customer refund disbursement '||v_refund.refund_number,
    v_refund.currency_code,p_exchange_rate,
    jsonb_build_array(
      jsonb_build_object('account_role_code','CUSTOMER_REFUNDS_PAYABLE',
        'description','Clear customer refund payable '||v_refund.refund_number,
        'debit',v_refund.refund_amount),
      jsonb_build_object('account_role_code','BANK_CASH_CONTROL',
        'description','Customer refund paid from '||v_account.account_name,
        'credit',v_refund.refund_amount)
    ),p_idempotency_key,p_actor_id
  );
  update finance.customer_refunds set refund_status='PAYOUT_DRAFTED',disbursement_journal_id=v_journal_id
    where customer_refund_id=p_customer_refund_id;
  insert into finance.customer_refund_events(customer_refund_id,event_type,event_data,actor_id)
  values(p_customer_refund_id,'REFUND_DISBURSEMENT_JOURNAL_DRAFTED',
    jsonb_build_object('journal_id',v_journal_id),p_actor_id);
  return v_journal_id;
end;
$$;

create or replace function finance.request_customer_payment_reversal(
  p_customer_payment_id uuid,
  p_reversal_number varchar,
  p_reversal_date date,
  p_reversal_reason text,
  p_idempotency_key uuid,
  p_actor_id uuid
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare
  v_payment sales.customer_payments%rowtype;
  v_receipt_request finance.subledger_journal_build_requests%rowtype;
  v_receipt_journal finance.journal_entries%rowtype;
  v_existing finance.customer_payment_reversal_requests%rowtype;
  v_reversal_journal_id uuid;
  v_fingerprint text;
begin
  if p_customer_payment_id is null or nullif(btrim(p_reversal_number),'') is null
    or p_reversal_date is null or nullif(btrim(p_reversal_reason),'') is null
    or p_idempotency_key is null or p_actor_id is null then
    raise exception 'Receipt, reversal number/date, reason, idempotency key and actor are required';
  end if;
  if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
  v_fingerprint:=md5(concat_ws('|',p_customer_payment_id,btrim(p_reversal_number),
    p_reversal_date,btrim(p_reversal_reason),p_actor_id));
  select * into v_existing from finance.customer_payment_reversal_requests
    where idempotency_key=p_idempotency_key for update;
  if found then
    if v_existing.request_fingerprint<>v_fingerprint then raise exception 'Idempotency key reused with different reversal inputs'; end if;
    return v_existing.reversal_journal_id;
  end if;
  select * into v_payment from sales.customer_payments
    where customer_payment_id=p_customer_payment_id for update;
  if not found or v_payment.payment_status<>'RECEIVED' then raise exception 'Only a received customer receipt can be reversed'; end if;
  if exists(select 1 from sales.customer_payment_allocations
    where customer_payment_id=p_customer_payment_id and allocation_status='ACTIVE') then
    raise exception 'Reverse and account for all active invoice allocations before reversing the receipt';
  end if;
  if exists(select 1 from finance.customer_receipt_settlements
    where customer_payment_id=p_customer_payment_id and settlement_status not in ('VOIDED','REVERSED')) then
    raise exception 'Reverse or void all customer receipt settlements before reversing the receipt';
  end if;
  if exists(select 1 from finance.customer_refunds
    where customer_payment_id=p_customer_payment_id and refund_status not in ('REJECTED','VOIDED')) then
    raise exception 'Resolve all customer refunds before reversing the receipt';
  end if;
  select * into v_receipt_request from finance.subledger_journal_build_requests
    where source_type='CUSTOMER_PAYMENT' and source_id=p_customer_payment_id
      and event_code='PAYMENT_RECEIVED';
  if not found then raise exception 'Original receipt journal request is missing'; end if;
  select * into v_receipt_journal from finance.journal_entries
    where journal_id=v_receipt_request.journal_id and journal_status='POSTED' for update;
  if not found then raise exception 'Original receipt journal must be POSTED before reversal'; end if;
  v_reversal_journal_id:=finance.create_journal_reversal(
    v_receipt_journal.journal_id,btrim(p_reversal_number),p_reversal_date,p_actor_id,btrim(p_reversal_reason)
  );
  insert into finance.customer_payment_reversal_requests(
    customer_payment_id,original_journal_id,reversal_journal_id,idempotency_key,
    request_fingerprint,reversal_number,reversal_date,reversal_reason,requested_by
  ) values(p_customer_payment_id,v_receipt_journal.journal_id,v_reversal_journal_id,
    p_idempotency_key,v_fingerprint,btrim(p_reversal_number),p_reversal_date,
    btrim(p_reversal_reason),p_actor_id);
  insert into finance.customer_payment_reversal_events(
    customer_payment_id,event_type,event_data,actor_id
  ) values(p_customer_payment_id,'RECEIPT_REVERSAL_JOURNAL_CREATED',
    jsonb_build_object('original_journal_id',v_receipt_journal.journal_id,
      'reversal_journal_id',v_reversal_journal_id,'reason',btrim(p_reversal_reason)),p_actor_id);
  return v_reversal_journal_id;
end;
$$;

create or replace function finance.finalize_customer_payment_reversal()
returns trigger
language plpgsql security definer set search_path=''
as $$
declare v_request finance.customer_payment_reversal_requests%rowtype;
begin
  if new.journal_status='POSTED' and old.journal_status is distinct from new.journal_status
     and new.reversal_of_journal_id is not null then
    select * into v_request from finance.customer_payment_reversal_requests
      where reversal_journal_id=new.journal_id;
    if found then
      update sales.customer_payments
        set payment_status='VOID',voided_at=now(),voided_by=new.posted_by,
            void_reason='Receipt reversed through approved GL journal '||new.journal_number
        where customer_payment_id=v_request.customer_payment_id and payment_status='RECEIVED';
      insert into finance.customer_payment_reversal_events(
        customer_payment_id,event_type,event_data,actor_id
      ) values(v_request.customer_payment_id,'RECEIPT_REVERSAL_POSTED',
        jsonb_build_object('original_journal_id',v_request.original_journal_id,
          'reversal_journal_id',new.journal_id,'journal_number',new.journal_number),new.posted_by);
      insert into sales.customer_payment_events(
        customer_payment_id,event_type,actor_id,reason,event_data
      ) values(v_request.customer_payment_id,'PAYMENT_VOIDED',new.posted_by,
        'Receipt reversed through posted GL reversal journal',
        jsonb_build_object('reversal_journal_id',new.journal_id));
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_finalize_customer_payment_reversal on finance.journal_entries;
create trigger trg_finalize_customer_payment_reversal
after update of journal_status on finance.journal_entries
for each row execute function finance.finalize_customer_payment_reversal();

create or replace function sales.void_customer_payment(
  p_customer_payment_id uuid,p_actor_id uuid,p_reason text
) returns void
language plpgsql security definer set search_path=''
as $$
declare v_payment sales.customer_payments%rowtype;
begin
  if p_customer_payment_id is null or p_actor_id is null or nullif(btrim(p_reason),'') is null then
    raise exception 'Payment, actor and void reason are required';
  end if;
  if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
  select * into v_payment from sales.customer_payments
    where customer_payment_id=p_customer_payment_id for update;
  if not found or v_payment.payment_status<>'RECEIVED' then raise exception 'Payment does not exist or is already void'; end if;
  if exists(select 1 from finance.subledger_journal_build_requests
    where source_type='CUSTOMER_PAYMENT' and source_id=p_customer_payment_id and event_code='PAYMENT_RECEIVED') then
    raise exception 'Journalised receipts must use finance.request_customer_payment_reversal and a posted reversal journal';
  end if;
  if exists(select 1 from sales.customer_payment_allocations
    where customer_payment_id=p_customer_payment_id and allocation_status='ACTIVE') then
    raise exception 'Reverse all active invoice allocations before voiding this unjournalised receipt';
  end if;
  update sales.customer_payments set payment_status='VOID',voided_at=now(),
    voided_by=p_actor_id,void_reason=btrim(p_reason)
    where customer_payment_id=p_customer_payment_id;
  insert into sales.customer_payment_events(
    customer_payment_id,event_type,actor_id,reason,event_data
  ) values(p_customer_payment_id,'PAYMENT_VOIDED',p_actor_id,btrim(p_reason),
    jsonb_build_object('amount',v_payment.payment_amount,'currency',v_payment.currency_code));
end;
$$;

revoke all on function finance.request_customer_refund(varchar,uuid,uuid,numeric,date,text,uuid,uuid) from public,anon,authenticated;
revoke all on function finance.approve_customer_refund(uuid,uuid) from public,anon,authenticated;
revoke all on function finance.build_customer_refund_journal_draft(uuid,varchar,numeric,uuid,uuid) from public,anon,authenticated;
revoke all on function finance.build_customer_refund_disbursement_journal_draft(uuid,varchar,numeric,uuid,uuid) from public,anon,authenticated;
revoke all on function finance.request_customer_payment_reversal(uuid,varchar,date,text,uuid,uuid) from public,anon,authenticated;
revoke all on function finance.finalize_customer_payment_reversal() from public,anon,authenticated;
revoke all on function sales.void_customer_payment(uuid,uuid,text) from public,anon,authenticated;
grant execute on function finance.request_customer_refund(varchar,uuid,uuid,numeric,date,text,uuid,uuid) to service_role;
grant execute on function finance.approve_customer_refund(uuid,uuid) to service_role;
grant execute on function finance.build_customer_refund_journal_draft(uuid,varchar,numeric,uuid,uuid) to service_role;
grant execute on function finance.build_customer_refund_disbursement_journal_draft(uuid,varchar,numeric,uuid,uuid) to service_role;
grant execute on function finance.request_customer_payment_reversal(uuid,varchar,date,text,uuid,uuid) to service_role;
grant execute on function sales.void_customer_payment(uuid,uuid,text) to service_role;
