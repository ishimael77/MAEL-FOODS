-- MAEL FOODS Migration 0025: Customer Receipt GL Draft Builder
-- A captured receipt is initially posted to receipt clearing against a customer
-- advance liability. Allocation to invoices is a separate reclassification event.
-- Bank settlement/reconciliation is deliberately not implied by receipt capture.
insert into finance.account_mapping_roles(account_role_code,account_role_name,expected_account_type,role_description,is_active)
values('CUSTOMER_ADVANCES','Customer advances and unapplied receipts','LIABILITY',
'Customer funds received but not yet allocated to approved receivables; reclassify when allocation is authorised.',true)
on conflict(account_role_code) do update set account_role_name=excluded.account_role_name,
 expected_account_type=excluded.expected_account_type,role_description=excluded.role_description,is_active=true;
create table finance.customer_payment_gl_build_events (
 event_id uuid primary key default gen_random_uuid(),
 customer_payment_id uuid not null references sales.customer_payments(customer_payment_id) on delete restrict,
 journal_id uuid not null references finance.journal_entries(journal_id) on delete restrict,
 event_type varchar(24) not null check(event_type='DRAFT_BUILT'),
 actor_id uuid not null references identity.profiles(user_id) on delete restrict,
 event_data jsonb not null default '{}'::jsonb,
 occurred_at timestamptz not null default now(),
 constraint customer_payment_gl_build_event_journal_unique unique(journal_id),
 constraint customer_payment_gl_build_event_payment_unique unique(customer_payment_id)
);
create or replace function finance.build_customer_payment_journal_draft(
 p_ledger_book_id uuid,p_customer_payment_id uuid,p_journal_number varchar,
 p_exchange_rate numeric,p_idempotency_key uuid,p_actor_id uuid
) returns uuid language plpgsql security definer set search_path=''
as $$
declare pay sales.customer_payments%rowtype; jid uuid; existing finance.subledger_journal_build_requests%rowtype; lines jsonb;
begin
 if p_ledger_book_id is null or p_customer_payment_id is null or nullif(btrim(p_journal_number),'') is null
 or p_exchange_rate is null or p_exchange_rate<=0 or p_idempotency_key is null or p_actor_id is null then
 raise exception 'Ledger, payment, journal number, positive exchange rate, idempotency key and actor are required'; end if;
 if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
 select * into pay from sales.customer_payments where customer_payment_id=p_customer_payment_id for update;
 if not found then raise exception 'Customer payment not found'; end if;
 if pay.payment_status<>'RECEIVED' or pay.voided_at is not null then raise exception 'Only received, non-voided customer payments can be journalised'; end if;
 if pay.payment_amount<=0 then raise exception 'Customer receipt amount must be positive'; end if;
 if not exists(select 1 from finance.ledger_books b where b.ledger_book_id=p_ledger_book_id
 and b.organisation_id=pay.organisation_id and b.book_status='ACTIVE') then
 raise exception 'Active ledger book must belong to receiving organisation'; end if;
 select * into existing from finance.subledger_journal_build_requests
 where ledger_book_id=p_ledger_book_id and source_type='CUSTOMER_PAYMENT'
 and source_id=p_customer_payment_id and event_code='PAYMENT_RECEIVED' for update;
 if found then
  if existing.idempotency_key<>p_idempotency_key then raise exception 'Payment already has a journal build request with a different idempotency key'; end if;
  return existing.journal_id;
 end if;
 lines:=jsonb_build_array(
 jsonb_build_object('account_role_code','CUSTOMER_RECEIPT_CLEARING','description','Customer receipt clearing — '||pay.receipt_number,'debit',pay.payment_amount),
 jsonb_build_object('account_role_code','CUSTOMER_ADVANCES','description','Unallocated customer receipt liability — '||pay.receipt_number,'credit',pay.payment_amount));
 jid:=finance.build_subledger_journal_draft(p_ledger_book_id,'CUSTOMER_PAYMENT',p_customer_payment_id,
 'PAYMENT_RECEIVED',p_journal_number,pay.payment_date,'Customer receipt '||pay.receipt_number,
 pay.currency_code,p_exchange_rate,lines,p_idempotency_key,p_actor_id);
 insert into finance.customer_payment_gl_build_events(customer_payment_id,journal_id,event_type,actor_id,event_data)
 values(p_customer_payment_id,jid,'DRAFT_BUILT',p_actor_id,jsonb_build_object(
 'receipt_number',pay.receipt_number,'payment_amount',pay.payment_amount,'currency_code',pay.currency_code,
 'exchange_rate',p_exchange_rate,'accounting_treatment','receipt clearing against customer advances; invoice allocation is a separate reclassification'));
 return jid;
end $$;
alter table finance.customer_payment_gl_build_events enable row level security;
revoke all on finance.customer_payment_gl_build_events from public,anon,authenticated;
grant select,insert on finance.customer_payment_gl_build_events to service_role;
revoke all on function finance.build_customer_payment_journal_draft(uuid,uuid,character varying,numeric,uuid,uuid) from public,anon,authenticated;
grant execute on function finance.build_customer_payment_journal_draft(uuid,uuid,character varying,numeric,uuid,uuid) to service_role;