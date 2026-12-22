-- MAEL FOODS Migration 0026: Customer Payment Allocation Accounting
-- Reclassifies unapplied customer advances to receivables when a receipt is
-- allocated; reversals create the exact opposite draft. Drafts never auto-post.
alter table finance.subledger_journal_build_requests drop constraint subledger_build_source_event_check;
alter table finance.subledger_journal_build_requests add constraint subledger_build_source_event_check check (
 (source_type='CUSTOMER_INVOICE' and event_code='INVOICE_ISSUED') or
 (source_type='CUSTOMER_PAYMENT' and event_code='PAYMENT_RECEIVED') or
 (source_type='CUSTOMER_PAYMENT_ALLOCATION' and event_code in ('ALLOCATION_POSTED','ALLOCATION_REVERSED')) or
 (source_type='SUPPLIER_BILL' and event_code='BILL_APPROVED') or
 (source_type='SUPPLIER_PAYMENT' and event_code='PAYMENT_PAID') or
 (source_type='INVENTORY_MOVEMENT' and event_code='MOVEMENT_POSTED'));
create or replace function finance.build_customer_payment_allocation_journal_draft(
 p_ledger_book_id uuid,p_customer_payment_allocation_id uuid,p_event_code varchar,
 p_journal_number varchar,p_exchange_rate numeric,p_idempotency_key uuid,p_actor_id uuid
) returns uuid language plpgsql security definer set search_path=''
as $$
declare
 a sales.customer_payment_allocations%rowtype; pay sales.customer_payments%rowtype;
 inv sales.customer_invoices%rowtype; receipt_req finance.subledger_journal_build_requests%rowtype;
 orig_req finance.subledger_journal_build_requests%rowtype; orig_journal finance.journal_entries%rowtype;
 existing finance.subledger_journal_build_requests%rowtype; jid uuid; lines jsonb; ev varchar(32);
begin
 if p_ledger_book_id is null or p_customer_payment_allocation_id is null
 or p_event_code not in ('ALLOCATION_POSTED','ALLOCATION_REVERSED')
 or nullif(btrim(p_journal_number),'') is null or p_exchange_rate is null or p_exchange_rate<=0
 or p_idempotency_key is null or p_actor_id is null then
 raise exception 'Complete ledger, allocation, event, journal number, positive FX rate, idempotency key and actor are required'; end if;
 if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
 select * into a from sales.customer_payment_allocations where customer_payment_allocation_id=p_customer_payment_allocation_id for update;
 if not found then raise exception 'Customer payment allocation not found'; end if;
 select * into pay from sales.customer_payments where customer_payment_id=a.customer_payment_id for update;
 select * into inv from sales.customer_invoices where customer_invoice_id=a.customer_invoice_id for update;
 if not found then raise exception 'Customer invoice not found'; end if;
 if pay.organisation_id<>inv.organisation_id or pay.currency_code<>inv.currency_code then raise exception 'Payment and invoice organisation and currency must match'; end if;
 if pay.payment_status<>'RECEIVED' or pay.voided_at is not null then raise exception 'Requires a received, non-voided receipt'; end if;
 if not exists(select 1 from finance.ledger_books b where b.ledger_book_id=p_ledger_book_id and b.organisation_id=pay.organisation_id and b.book_status='ACTIVE') then raise exception 'Active ledger book must belong to customer organisation'; end if;
 select * into receipt_req from finance.subledger_journal_build_requests where ledger_book_id=p_ledger_book_id
 and source_type='CUSTOMER_PAYMENT' and source_id=pay.customer_payment_id and event_code='PAYMENT_RECEIVED';
 if not found then raise exception 'Receipt journal must be built before allocation accounting'; end if;
 select * into orig_journal from finance.journal_entries where journal_id=receipt_req.journal_id;
 if not found or orig_journal.journal_status<>'POSTED' then raise exception 'Receipt journal must be POSTED first'; end if;
 ev:=p_event_code;
 if ev='ALLOCATION_POSTED' then
  if a.allocation_status<>'ACTIVE' then raise exception 'Only active allocations can be accounted'; end if;
  if inv.invoice_status<>'ISSUED' or inv.voided_at is not null then raise exception 'Requires issued, non-voided invoice'; end if;
  lines:=jsonb_build_array(
   jsonb_build_object('account_role_code','CUSTOMER_ADVANCES','description','Release customer advance for receipt '||pay.receipt_number,'debit',a.allocated_amount),
   jsonb_build_object('account_role_code','TRADE_RECEIVABLES','description','Apply receipt to invoice '||inv.invoice_number,'credit',a.allocated_amount));
 else
  if a.allocation_status<>'REVERSED' then raise exception 'Only reversed allocations can be reversal-accounted'; end if;
  select * into orig_req from finance.subledger_journal_build_requests where ledger_book_id=p_ledger_book_id
  and source_type='CUSTOMER_PAYMENT_ALLOCATION' and source_id=a.customer_payment_allocation_id and event_code='ALLOCATION_POSTED';
  if not found then raise exception 'Original allocation journal request not found'; end if;
  select * into orig_journal from finance.journal_entries where journal_id=orig_req.journal_id;
  if not found or orig_journal.journal_status<>'POSTED' then raise exception 'Original allocation journal must be POSTED before reversal'; end if;
  lines:=jsonb_build_array(
   jsonb_build_object('account_role_code','TRADE_RECEIVABLES','description','Reverse allocation from invoice '||inv.invoice_number,'debit',a.allocated_amount),
   jsonb_build_object('account_role_code','CUSTOMER_ADVANCES','description','Restore customer advance for receipt '||pay.receipt_number,'credit',a.allocated_amount));
 end if;
 select * into existing from finance.subledger_journal_build_requests where ledger_book_id=p_ledger_book_id
 and source_type='CUSTOMER_PAYMENT_ALLOCATION' and source_id=a.customer_payment_allocation_id and event_code=ev for update;
 if found then
  if existing.idempotency_key<>p_idempotency_key then raise exception 'Allocation event already has a different idempotency key'; end if;
  return existing.journal_id;
 end if;
 jid:=finance.build_subledger_journal_draft(p_ledger_book_id,'CUSTOMER_PAYMENT_ALLOCATION',
 a.customer_payment_allocation_id,ev,p_journal_number,pay.payment_date,
 case when ev='ALLOCATION_POSTED' then 'Customer payment allocation to invoice '||inv.invoice_number
 else 'Reversal of customer payment allocation to invoice '||inv.invoice_number end,
 pay.currency_code,p_exchange_rate,lines,p_idempotency_key,p_actor_id);
 insert into finance.customer_payment_gl_build_events(customer_payment_id,journal_id,event_type,actor_id,event_data)
 values(pay.customer_payment_id,jid,'DRAFT_BUILT',p_actor_id,jsonb_build_object(
 'allocation_id',a.customer_payment_allocation_id,'invoice_id',inv.customer_invoice_id,
 'invoice_number',inv.invoice_number,'event_code',ev,'allocated_amount',a.allocated_amount,
 'currency_code',pay.currency_code,'exchange_rate',p_exchange_rate));
 return jid;
end $$;
revoke all on function finance.build_customer_payment_allocation_journal_draft(uuid,uuid,character varying,character varying,numeric,uuid,uuid) from public,anon,authenticated;
grant execute on function finance.build_customer_payment_allocation_journal_draft(uuid,uuid,character varying,character varying,numeric,uuid,uuid) to service_role;