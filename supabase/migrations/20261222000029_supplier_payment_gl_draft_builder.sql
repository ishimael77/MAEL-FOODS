-- MAEL FOODS Migration 0029: Supplier Payment GL Draft Builder
-- Recognise executed disbursements into supplier-payment clearing.
-- Until bill allocation, the debit remains in supplier advances/unapplied funds.
-- A later allocation journal will reclassify that balance to trade payables.
create table finance.supplier_payment_gl_build_events (
 event_id uuid primary key default gen_random_uuid(),
 supplier_payment_id uuid not null references finance.supplier_payments(supplier_payment_id) on delete restrict,
 journal_id uuid not null references finance.journal_entries(journal_id) on delete restrict,
 event_type varchar(24) not null check(event_type='DRAFT_BUILT'),
 actor_id uuid not null references identity.profiles(user_id) on delete restrict,
 event_data jsonb not null default '{}'::jsonb,
 occurred_at timestamptz not null default now(),
 constraint supplier_payment_gl_event_journal_unique unique(journal_id),
 constraint supplier_payment_gl_event_payment_unique unique(supplier_payment_id)
);
create or replace function finance.build_supplier_payment_journal_draft(
 p_ledger_book_id uuid,p_supplier_payment_id uuid,p_journal_number varchar,
 p_exchange_rate numeric,p_idempotency_key uuid,p_actor_id uuid
) returns uuid language plpgsql security definer set search_path=''
as $$
declare p finance.supplier_payments%rowtype; jid uuid; lines jsonb;
begin
 if p_ledger_book_id is null or p_supplier_payment_id is null or nullif(btrim(p_journal_number),'') is null
  or p_exchange_rate is null or p_exchange_rate<=0 or p_idempotency_key is null or p_actor_id is null then
  raise exception 'Ledger, payment, journal number, positive FX rate, idempotency key and actor are required'; end if;
 if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
 select * into p from finance.supplier_payments where supplier_payment_id=p_supplier_payment_id for update;
 if not found then raise exception 'Supplier payment not found'; end if;
 if p.payment_status<>'PAID' or p.paid_at is null or p.paid_by is null or p.payment_amount<=0 then
  raise exception 'Only executed positive supplier payments can be journalised'; end if;
 if not exists(select 1 from finance.ledger_books lb where lb.ledger_book_id=p_ledger_book_id
  and lb.organisation_id=p.supplier_organisation_id and lb.book_status='ACTIVE') then
  raise exception 'Active ledger book must belong to supplier payment organisation'; end if;
 -- Delegate all replay validation to the generic builder's full request fingerprint.
 lines:=jsonb_build_array(
  jsonb_build_object('account_role_code','SUPPLIER_ADVANCES','description','Supplier funds pending bill allocation — '||p.payment_number,'debit',p.payment_amount),
  jsonb_build_object('account_role_code','SUPPLIER_PAYMENT_CLEARING','description','Supplier payment clearing — '||p.payment_number,'credit',p.payment_amount));
 jid:=finance.build_subledger_journal_draft(p_ledger_book_id,'SUPPLIER_PAYMENT',p.supplier_payment_id,'PAYMENT_PAID',
  p_journal_number,p.payment_date,'Executed supplier payment '||p.payment_number,p.currency_code,
  p_exchange_rate,lines,p_idempotency_key,p_actor_id);
 insert into finance.supplier_payment_gl_build_events(supplier_payment_id,journal_id,event_type,actor_id,event_data)
 values(p.supplier_payment_id,jid,'DRAFT_BUILT',p_actor_id,jsonb_build_object(
  'payment_number',p.payment_number,'payment_amount',p.payment_amount,'payment_purpose',p.payment_purpose,
  'payment_method',p.payment_method,'currency_code',p.currency_code,'exchange_rate',p_exchange_rate,
  'accounting_treatment','Supplier advances pending bill allocation; credit supplier payment clearing'));
 return jid;
end $$;
alter table finance.supplier_payment_gl_build_events enable row level security;
revoke all on finance.supplier_payment_gl_build_events from public,anon,authenticated;
grant select,insert on finance.supplier_payment_gl_build_events to service_role;
revoke all on function finance.build_supplier_payment_journal_draft(uuid,uuid,character varying,numeric,uuid,uuid) from public,anon,authenticated;
grant execute on function finance.build_supplier_payment_journal_draft(uuid,uuid,character varying,numeric,uuid,uuid) to service_role;