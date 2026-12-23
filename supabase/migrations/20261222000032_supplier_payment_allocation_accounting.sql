-- MAEL FOODS Migration 0032: Supplier payment and advance allocation accounting
begin;

alter table finance.subledger_journal_build_requests
 drop constraint if exists subledger_build_source_event_check;
alter table finance.subledger_journal_build_requests
 add constraint subledger_build_source_event_check check (
  (source_type='CUSTOMER_INVOICE' and event_code='INVOICE_ISSUED')
  or (source_type='CUSTOMER_PAYMENT' and event_code='PAYMENT_RECEIVED')
  or (source_type='SUPPLIER_BILL' and event_code in ('BILL_APPROVED','BILL_APPROVED_GRNI'))
  or (source_type='SUPPLIER_PAYMENT' and event_code='PAYMENT_PAID')
  or (source_type='INVENTORY_MOVEMENT' and event_code='MOVEMENT_POSTED')
  or (source_type='CUSTOMER_PAYMENT_ALLOCATION' and event_code in ('ALLOCATION_POSTED','ALLOCATION_REVERSED'))
  or (source_type='SUPPLIER_PAYMENT_ALLOCATION' and event_code in ('ALLOCATION_POSTED','ALLOCATION_REVERSED'))
  or (source_type='SUPPLIER_ADVANCE_ALLOCATION' and event_code in ('ALLOCATION_POSTED','ALLOCATION_REVERSED'))
 );

create table if not exists finance.supplier_allocation_gl_build_events (
 event_id uuid primary key default gen_random_uuid(),
 allocation_type varchar(40) not null check (allocation_type in ('PAYMENT','ADVANCE')),
 allocation_id uuid not null,
 ledger_book_id uuid not null references finance.ledger_books(ledger_book_id) on delete restrict,
 event_code varchar(32) not null check (event_code in ('ALLOCATION_POSTED','ALLOCATION_REVERSED')),
 journal_id uuid not null references finance.journal_entries(journal_id) on delete restrict,
 idempotency_key uuid not null unique,
 request_fingerprint text not null,
 actor_id uuid not null references identity.profiles(user_id) on delete restrict,
 event_data jsonb not null default '{}'::jsonb,
 occurred_at timestamptz not null default now(),
 unique(allocation_type,allocation_id,event_code),
 unique(journal_id)
);
alter table finance.supplier_allocation_gl_build_events enable row level security;
revoke all on finance.supplier_allocation_gl_build_events from public,anon,authenticated;
grant select,insert on finance.supplier_allocation_gl_build_events to service_role;

create or replace function finance.build_supplier_allocation_journal_draft(
 p_ledger_book_id uuid,
 p_allocation_type varchar,
 p_allocation_id uuid,
 p_event_code varchar,
 p_journal_number varchar,
 p_exchange_rate numeric,
 p_idempotency_key uuid,
 p_actor_id uuid
) returns uuid
language plpgsql
security definer
set search_path=''
as $$
declare
 v_payment finance.supplier_payments%rowtype;
 v_bill procurement.supplier_bills%rowtype;
 v_amount numeric;
 v_currency varchar(3);
 v_supplier_id uuid;
 v_paying_org_id uuid;
 v_payment_id uuid;
 v_status varchar;
 v_allocated_at timestamptz;
 v_book finance.ledger_books%rowtype;
 v_existing finance.supplier_allocation_gl_build_events%rowtype;
 v_source_type varchar(48);
 v_debit_role varchar(48);
 v_credit_role varchar(48);
 v_lines jsonb;
 v_fingerprint text;
 v_journal_id uuid;
begin
 if p_ledger_book_id is null or p_allocation_id is null
  or p_allocation_type not in ('PAYMENT','ADVANCE')
  or p_event_code not in ('ALLOCATION_POSTED','ALLOCATION_REVERSED')
  or nullif(btrim(p_journal_number),'') is null
  or p_exchange_rate is null or p_exchange_rate<=0
  or p_idempotency_key is null or p_actor_id is null then
  raise exception 'Complete supplier allocation journal parameters are required';
 end if;
 if not exists(select 1 from identity.profiles where user_id=p_actor_id) then
  raise exception 'Valid actor required';
 end if;

 if p_allocation_type='PAYMENT' then
  select a.allocated_amount,a.allocation_status,a.allocated_at,a.supplier_payment_id,
         b.supplier_bill_id,b.supplier_organisation_id,b.currency_code
   into v_amount,v_status,v_allocated_at,v_payment_id,v_bill.supplier_bill_id,
        v_supplier_id,v_currency
  from finance.supplier_payment_allocations a
  join procurement.supplier_bills b using(supplier_bill_id)
  where a.supplier_payment_allocation_id=p_allocation_id;
  if not found then raise exception 'Supplier payment allocation not found'; end if;
  v_source_type:='SUPPLIER_PAYMENT_ALLOCATION';
  v_debit_role:='TRADE_PAYABLES';
  v_credit_role:='SUPPLIER_PAYMENT_CLEARING';
 else
  select a.allocated_amount,a.allocation_status,a.allocated_at,a.supplier_payment_id,
         b.supplier_bill_id,b.supplier_organisation_id,b.currency_code
   into v_amount,v_status,v_allocated_at,v_payment_id,v_bill.supplier_bill_id,
        v_supplier_id,v_currency
  from finance.supplier_advance_allocations a
  join procurement.supplier_bills b using(supplier_bill_id)
  where a.supplier_advance_allocation_id=p_allocation_id;
  if not found then raise exception 'Supplier advance allocation not found'; end if;
  v_source_type:='SUPPLIER_ADVANCE_ALLOCATION';
  v_debit_role:='TRADE_PAYABLES';
  v_credit_role:='SUPPLIER_ADVANCES';
 end if;

 select * into v_payment from finance.supplier_payments
 where supplier_payment_id=v_payment_id for update;
 if not found or v_payment.payment_status<>'PAID'
  or v_payment.paid_at is null or v_payment.paying_organisation_id is null then
  raise exception 'Allocation must belong to an executed payment with a paying legal entity';
 end if;
 if v_payment.payment_purpose<>(case when p_allocation_type='ADVANCE'
   then 'SUPPLIER_ADVANCE' else 'BILL_SETTLEMENT' end) then
  raise exception 'Payment purpose does not match allocation type';
 end if;
 if v_payment.supplier_organisation_id<>v_supplier_id
  or v_payment.currency_code<>v_currency then
  raise exception 'Payment and supplier bill supplier/currency must match';
 end if;
 if (p_event_code='ALLOCATION_POSTED' and v_status<>'ACTIVE')
  or (p_event_code='ALLOCATION_REVERSED' and v_status<>'REVERSED') then
  raise exception 'Allocation status does not match requested accounting event';
 end if;

 select * into v_book from finance.ledger_books
 where ledger_book_id=p_ledger_book_id and book_status='ACTIVE' for update;
 if not found or v_book.organisation_id<>v_payment.paying_organisation_id then
  raise exception 'Active ledger book must belong to the payment-making organisation';
 end if;
 if v_currency=v_book.functional_currency_code and p_exchange_rate<>1 then
  raise exception 'Functional-currency allocation must use exchange rate 1';
 end if;

 v_fingerprint:=md5(concat_ws('|',p_ledger_book_id::text,p_allocation_type,
  p_allocation_id::text,p_event_code,p_journal_number,p_exchange_rate::text,
  v_amount::text,v_currency));
 select * into v_existing from finance.supplier_allocation_gl_build_events
 where allocation_type=p_allocation_type and allocation_id=p_allocation_id
  and event_code=p_event_code for update;
 if found then
  if v_existing.idempotency_key<>p_idempotency_key
   or v_existing.ledger_book_id<>p_ledger_book_id
   or v_existing.request_fingerprint<>v_fingerprint then
   raise exception 'Allocation accounting event already exists with different inputs';
  end if;
  return v_existing.journal_id;
 end if;

 if p_event_code='ALLOCATION_REVERSED' then
  v_lines:=jsonb_build_array(
   jsonb_build_object('account_role_code',v_credit_role,'description','Reverse supplier allocation clearing','debit',v_amount),
   jsonb_build_object('account_role_code',v_debit_role,'description','Reverse supplier payable settlement','credit',v_amount)
  );
 else
  v_lines:=jsonb_build_array(
   jsonb_build_object('account_role_code',v_debit_role,'description','Supplier payable settled','debit',v_amount),
   jsonb_build_object('account_role_code',v_credit_role,'description','Supplier payment/advance applied','credit',v_amount)
  );
 end if;

 v_journal_id:=finance.build_subledger_journal_draft(
  p_ledger_book_id,v_source_type,p_allocation_id,p_event_code,
  p_journal_number,coalesce(v_allocated_at::date,current_date),
  'Supplier '||lower(p_allocation_type)||' allocation '||p_event_code,
  v_currency,p_exchange_rate,v_lines,p_idempotency_key,p_actor_id
 );

 insert into finance.supplier_allocation_gl_build_events(
  allocation_type,allocation_id,ledger_book_id,event_code,journal_id,
  idempotency_key,request_fingerprint,actor_id,event_data
 ) values (
  p_allocation_type,p_allocation_id,p_ledger_book_id,p_event_code,v_journal_id,
  p_idempotency_key,v_fingerprint,p_actor_id,
  jsonb_build_object('amount',v_amount,'currency_code',v_currency,
   'supplier_organisation_id',v_supplier_id,'supplier_payment_id',v_payment_id,
   'source_type',v_source_type)
 );
 return v_journal_id;
end;
$$;

revoke all on function finance.build_supplier_allocation_journal_draft(uuid,character varying,uuid,character varying,character varying,numeric,uuid,uuid)
 from public,anon,authenticated;
grant execute on function finance.build_supplier_allocation_journal_draft(uuid,character varying,uuid,character varying,character varying,numeric,uuid,uuid)
 to service_role;

commit;