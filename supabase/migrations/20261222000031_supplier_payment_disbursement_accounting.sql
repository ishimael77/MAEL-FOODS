-- MAEL FOODS Migration 0031: Supplier Payment Disbursement Accounting
-- Adds the paying legal entity, and journals executed supplier payments without prematurely clearing AP.
begin;

alter table finance.supplier_payments
  add column if not exists paying_organisation_id uuid
  references org.organisations(organisation_id) on delete restrict;

create index if not exists supplier_payments_paying_organisation_idx
  on finance.supplier_payments(paying_organisation_id, payment_date);

-- This account is the configured cash/bank control account for the ledger book.
insert into finance.account_mapping_roles
  (account_role_code,account_role_name,expected_account_type,role_description,is_active)
values
  ('BANK_CASH_CONTROL','Bank and Cash Control','ASSET',
   'Control account for cash and bank balances credited when supplier disbursements are executed.',true)
on conflict (account_role_code) do update
set account_role_name=excluded.account_role_name,
    expected_account_type=excluded.expected_account_type,
    role_description=excluded.role_description,
    is_active=true;

-- Extend the existing payment journal event table with request identity.
alter table finance.supplier_payment_gl_build_events
  add column if not exists ledger_book_id uuid references finance.ledger_books(ledger_book_id) on delete restrict,
  add column if not exists idempotency_key uuid,
  add column if not exists request_fingerprint text;

create unique index if not exists supplier_payment_gl_idempotency_uq
  on finance.supplier_payment_gl_build_events(idempotency_key)
  where idempotency_key is not null;

alter table finance.supplier_payment_gl_build_events enable row level security;
revoke all on finance.supplier_payment_gl_build_events from public,anon,authenticated;
grant select,insert on finance.supplier_payment_gl_build_events to service_role;

-- New write path. The legacy record_supplier_payment RPC remains available for compatibility,
-- but a payment without paying_organisation_id cannot be journalised.
create or replace function finance.record_supplier_payment_for_entity(
 p_payment_number varchar,
 p_idempotency_key uuid,
 p_paying_organisation_id uuid,
 p_supplier_organisation_id uuid,
 p_currency_code varchar,
 p_payment_amount numeric,
 p_payment_method varchar,
 p_payment_reference varchar,
 p_payment_date date,
 p_payment_purpose varchar,
 p_actor_id uuid,
 p_notes text default null
) returns uuid
language plpgsql
security definer
set search_path=''
as $$
declare
 old finance.supplier_payments%rowtype;
 v_id uuid;
 v_fingerprint text;
begin
 if p_idempotency_key is null or p_actor_id is null
   or p_paying_organisation_id is null or p_supplier_organisation_id is null
   or nullif(btrim(p_payment_number),'') is null
   or p_currency_code is null or p_payment_amount is null or p_payment_amount<=0
   or p_payment_method is null or p_payment_date is null
   or p_payment_purpose not in ('BILL_SETTLEMENT','SUPPLIER_ADVANCE') then
  raise exception 'Complete payment details, paying entity, supplier, currency, amount and actor are required';
 end if;
 if not exists(select 1 from identity.profiles where user_id=p_actor_id) then
  raise exception 'Valid actor required';
 end if;
 if not exists(select 1 from org.organisations where organisation_id=p_paying_organisation_id)
   or not exists(select 1 from org.organisations where organisation_id=p_supplier_organisation_id)
   or not exists(select 1 from core.currencies where currency_code=p_currency_code) then
  raise exception 'Paying organisation, supplier organisation and currency must exist';
 end if;
 if p_payment_method not in ('CASH','BANK_TRANSFER','MOBILE_MONEY','CARD','CHEQUE','OTHER') then
  raise exception 'Unsupported supplier payment method';
 end if;

 v_fingerprint:=md5(concat_ws('|',p_payment_number,p_paying_organisation_id::text,
   p_supplier_organisation_id::text,p_currency_code,p_payment_amount::text,p_payment_method,
   coalesce(p_payment_reference,''),p_payment_date::text,p_payment_purpose,coalesce(p_notes,'')));

 select sp.* into old
 from finance.supplier_payment_requests q
 join finance.supplier_payments sp using(supplier_payment_id)
 where q.idempotency_key=p_idempotency_key
 for update of sp;
 if found then
  if old.payment_number<>p_payment_number
    or old.paying_organisation_id is distinct from p_paying_organisation_id
    or old.supplier_organisation_id<>p_supplier_organisation_id
    or old.currency_code<>p_currency_code or old.payment_amount<>p_payment_amount
    or old.payment_method<>p_payment_method
    or old.payment_reference is distinct from p_payment_reference
    or old.payment_date<>p_payment_date or old.payment_purpose<>p_payment_purpose
    or old.notes is distinct from p_notes then
   raise exception 'Idempotency key reused with different supplier payment data';
  end if;
  return old.supplier_payment_id;
 end if;

 insert into finance.supplier_payments(
  payment_number,paying_organisation_id,supplier_organisation_id,currency_code,
  payment_amount,payment_method,payment_reference,payment_date,payment_purpose,requested_by,notes
 ) values (
  p_payment_number,p_paying_organisation_id,p_supplier_organisation_id,p_currency_code,
  p_payment_amount,p_payment_method,p_payment_reference,p_payment_date,p_payment_purpose,p_actor_id,p_notes
 ) returning supplier_payment_id into v_id;

 insert into finance.supplier_payment_requests(idempotency_key,supplier_payment_id,requested_by)
 values(p_idempotency_key,v_id,p_actor_id);

 insert into finance.supplier_payment_events(supplier_payment_id,event_type,event_data,actor_id)
 values(v_id,'RECORDED',jsonb_build_object(
  'amount',p_payment_amount,'purpose',p_payment_purpose,
  'paying_organisation_id',p_paying_organisation_id,
  'supplier_organisation_id',p_supplier_organisation_id
 ),p_actor_id);
 return v_id;
end;
$$;

create or replace function finance.build_supplier_payment_disbursement_journal_draft(
 p_ledger_book_id uuid,
 p_supplier_payment_id uuid,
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
 p finance.supplier_payments%rowtype;
 b finance.ledger_books%rowtype;
 old_event finance.supplier_payment_gl_build_events%rowtype;
 v_fingerprint text;
 v_lines jsonb;
 v_journal_id uuid;
 v_debit_role varchar(48);
begin
 if p_ledger_book_id is null or p_supplier_payment_id is null
  or nullif(btrim(p_journal_number),'') is null or p_exchange_rate is null or p_exchange_rate<=0
  or p_idempotency_key is null or p_actor_id is null then
  raise exception 'Ledger book, executed payment, journal number, FX rate, idempotency key and actor are required';
 end if;
 if not exists(select 1 from identity.profiles where user_id=p_actor_id) then
  raise exception 'Valid actor required';
 end if;

 select * into p from finance.supplier_payments
 where supplier_payment_id=p_supplier_payment_id for update;
 if not found or p.payment_status<>'PAID' or p.paid_at is null or p.paid_by is null then
  raise exception 'Only executed supplier payments can be journalised';
 end if;
 if p.paying_organisation_id is null then
  raise exception 'Payment must identify the paying legal entity before journalisation';
 end if;

 select * into b from finance.ledger_books
 where ledger_book_id=p_ledger_book_id and book_status='ACTIVE' for update;
 if not found or b.organisation_id<>p.paying_organisation_id then
  raise exception 'Active ledger book must belong to the payment-making organisation';
 end if;
 if p.currency_code=b.functional_currency_code and p_exchange_rate<>1 then
  raise exception 'Functional-currency payment must use exchange rate 1';
 end if;

 v_fingerprint:=md5(concat_ws('|',p_ledger_book_id::text,p.supplier_payment_id::text,
  p_journal_number,p_exchange_rate::text,p.payment_amount::text,p.currency_code,p.payment_purpose));

 select * into old_event from finance.supplier_payment_gl_build_events
 where supplier_payment_id=p.supplier_payment_id for update;
 if found then
  if old_event.idempotency_key is distinct from p_idempotency_key
    or old_event.ledger_book_id is distinct from p_ledger_book_id
    or old_event.request_fingerprint is distinct from v_fingerprint then
   raise exception 'Supplier payment already has a journal build with different inputs';
  end if;
  return old_event.journal_id;
 end if;

 if p.payment_purpose='BILL_SETTLEMENT' then
  v_debit_role:='SUPPLIER_PAYMENT_CLEARING';
 elsif p.payment_purpose='SUPPLIER_ADVANCE' then
  v_debit_role:='SUPPLIER_ADVANCES';
 else
  raise exception 'Unsupported supplier payment purpose';
 end if;

 v_lines:=jsonb_build_array(
  jsonb_build_object('account_role_code',v_debit_role,
   'description',case when p.payment_purpose='SUPPLIER_ADVANCE'
     then 'Supplier advance disbursed — '||p.payment_number
     else 'Supplier payment pending bill allocation — '||p.payment_number end,
   'debit',p.payment_amount),
  jsonb_build_object('account_role_code','BANK_CASH_CONTROL',
   'description','Cash/bank disbursement — '||p.payment_number,
   'credit',p.payment_amount)
 );

 v_journal_id:=finance.build_subledger_journal_draft(
  p_ledger_book_id,'SUPPLIER_PAYMENT',p.supplier_payment_id,'PAYMENT_PAID',
  p_journal_number,p.payment_date,'Supplier payment disbursement — '||p.payment_number,
  p.currency_code,p_exchange_rate,v_lines,p_idempotency_key,p_actor_id
 );

 insert into finance.supplier_payment_gl_build_events(
  supplier_payment_id,journal_id,event_type,actor_id,event_data,
  ledger_book_id,idempotency_key,request_fingerprint
 ) values (
  p.supplier_payment_id,v_journal_id,'DRAFT_BUILT',p_actor_id,
  jsonb_build_object('payment_number',p.payment_number,'payment_purpose',p.payment_purpose,
   'payment_amount',p.payment_amount,'currency_code',p.currency_code,
   'paying_organisation_id',p.paying_organisation_id,'supplier_organisation_id',p.supplier_organisation_id),
  p_ledger_book_id,p_idempotency_key,v_fingerprint
 );
 return v_journal_id;
end;
$$;

revoke all on function finance.record_supplier_payment_for_entity(varchar,uuid,uuid,uuid,varchar,numeric,varchar,varchar,date,varchar,uuid,text)
 from public,anon,authenticated;
grant execute on function finance.record_supplier_payment_for_entity(varchar,uuid,uuid,uuid,varchar,numeric,varchar,varchar,date,varchar,uuid,text)
 to service_role;

revoke all on function finance.build_supplier_payment_disbursement_journal_draft(uuid,uuid,character varying,numeric,uuid,uuid)
 from public,anon,authenticated;
grant execute on function finance.build_supplier_payment_disbursement_journal_draft(uuid,uuid,character varying,numeric,uuid,uuid)
 to service_role;

commit;