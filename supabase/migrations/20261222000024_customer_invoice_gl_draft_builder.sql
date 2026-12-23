-- MAEL FOODS Migration 0024: Customer Invoice General Ledger Draft Builder
-- Creates balanced, traceable DRAFT journals for issued customer invoices.
-- It does not submit, approve, post, or create the final subledger link.
create table finance.customer_invoice_gl_build_events (
 event_id uuid primary key default gen_random_uuid(),
 customer_invoice_id uuid not null references sales.customer_invoices(customer_invoice_id) on delete restrict,
 journal_id uuid not null references finance.journal_entries(journal_id) on delete restrict,
 event_type varchar(24) not null check(event_type='DRAFT_BUILT'),
 actor_id uuid not null references identity.profiles(user_id) on delete restrict,
 event_data jsonb not null default '{}'::jsonb,
 occurred_at timestamptz not null default now(),
 constraint customer_invoice_gl_build_event_journal_unique unique(journal_id)
);
create or replace function finance.build_customer_invoice_journal_draft(
 p_ledger_book_id uuid,p_customer_invoice_id uuid,p_journal_number varchar,
 p_exchange_rate numeric,p_idempotency_key uuid,p_actor_id uuid
) returns uuid language plpgsql security definer set search_path=''
as $$
declare
 inv sales.customer_invoices%rowtype; v_subtotal numeric(20,4); v_discount numeric(20,4);
 v_tax numeric(20,4); v_line_total numeric(20,4); v_expected_total numeric(20,4);
 v_lines jsonb; v_journal_id uuid; v_existing finance.subledger_journal_build_requests%rowtype;
begin
 if p_ledger_book_id is null or p_customer_invoice_id is null or nullif(btrim(p_journal_number),'') is null
 or p_exchange_rate is null or p_exchange_rate<=0 or p_idempotency_key is null or p_actor_id is null then
 raise exception 'Ledger, invoice, journal number, positive exchange rate, idempotency key and actor are required'; end if;
 if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
 select * into inv from sales.customer_invoices where customer_invoice_id=p_customer_invoice_id for update;
 if not found then raise exception 'Customer invoice not found'; end if;
 if inv.invoice_status<>'ISSUED' or inv.voided_at is not null then raise exception 'Only issued, non-voided customer invoices can be journalised'; end if;
 if not exists(select 1 from finance.ledger_books b join sales.sales_orders so on so.organisation_id=b.organisation_id
 where b.ledger_book_id=p_ledger_book_id and so.sales_order_id=inv.sales_order_id and b.book_status='ACTIVE') then
 raise exception 'Active ledger book must belong to invoice selling organisation'; end if;
 select coalesce(sum(l.subtotal),0),coalesce(sum(l.discount_amount),0),
 coalesce(sum(l.tax_amount),0),coalesce(sum(l.line_total),0)
 into v_subtotal,v_discount,v_tax,v_line_total from sales.customer_invoice_lines l
 where l.customer_invoice_id=p_customer_invoice_id;
 if v_subtotal<>inv.subtotal or v_discount<>inv.discount_total or v_tax<>inv.tax_total or v_line_total<>inv.grand_total then
 raise exception 'Invoice header totals do not reconcile to invoice lines'; end if;
 v_expected_total:=v_subtotal-v_discount+v_tax;
 if v_expected_total<>inv.grand_total or inv.grand_total<=0 or v_subtotal<v_discount or v_discount<0 or v_tax<0 then
 raise exception 'Invoice arithmetic is invalid or does not reconcile'; end if;
 select * into v_existing from finance.subledger_journal_build_requests
 where ledger_book_id=p_ledger_book_id and source_type='CUSTOMER_INVOICE'
 and source_id=p_customer_invoice_id and event_code='INVOICE_ISSUED' for update;
 if found then
  if v_existing.idempotency_key<>p_idempotency_key then raise exception 'Invoice already has a journal build request with a different idempotency key'; end if;
  return v_existing.journal_id;
 end if;
 v_lines:=jsonb_build_array(jsonb_build_object('account_role_code','TRADE_RECEIVABLES',
 'description','Customer receivable — invoice '||inv.invoice_number,'debit',inv.grand_total));
 if v_discount>0 then v_lines:=v_lines||jsonb_build_array(jsonb_build_object(
 'account_role_code','SALES_DISCOUNTS','description','Sales discounts — invoice '||inv.invoice_number,'debit',v_discount)); end if;
 if v_subtotal-v_discount>0 then v_lines:=v_lines||jsonb_build_array(jsonb_build_object(
 'account_role_code','SALES_REVENUE','description','Net sales revenue — invoice '||inv.invoice_number,'credit',v_subtotal-v_discount)); end if;
 if v_tax>0 then v_lines:=v_lines||jsonb_build_array(jsonb_build_object(
 'account_role_code','OUTPUT_TAX_PAYABLE','description','Output tax — invoice '||inv.invoice_number,'credit',v_tax)); end if;
 v_journal_id:=finance.build_subledger_journal_draft(p_ledger_book_id,'CUSTOMER_INVOICE',
 p_customer_invoice_id,'INVOICE_ISSUED',p_journal_number,inv.invoice_date,
 'Customer invoice '||inv.invoice_number,inv.currency_code,p_exchange_rate,v_lines,p_idempotency_key,p_actor_id);
 insert into finance.customer_invoice_gl_build_events(customer_invoice_id,journal_id,event_type,actor_id,event_data)
 values(p_customer_invoice_id,v_journal_id,'DRAFT_BUILT',p_actor_id,
 jsonb_build_object('invoice_number',inv.invoice_number,'subtotal',v_subtotal,
 'discount_total',v_discount,'tax_total',v_tax,'grand_total',inv.grand_total,
 'currency_code',inv.currency_code,'exchange_rate',p_exchange_rate));
 return v_journal_id;
end $$;
alter table finance.customer_invoice_gl_build_events enable row level security;
revoke all on finance.customer_invoice_gl_build_events from public,anon,authenticated;
grant select,insert on finance.customer_invoice_gl_build_events to service_role;
revoke all on function finance.build_customer_invoice_journal_draft(uuid,uuid,character varying,numeric,uuid,uuid) from public,anon,authenticated;
grant execute on function finance.build_customer_invoice_journal_draft(uuid,uuid,character varying,numeric,uuid,uuid) to service_role;