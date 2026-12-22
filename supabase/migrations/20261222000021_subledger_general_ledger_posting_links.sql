-- MAEL FOODS Migration 0021: Subledger-to-General-Ledger Posting Links
create table finance.subledger_posting_links (subledger_posting_link_id uuid not null default gen_random_uuid(),
  ledger_book_id uuid not null,
  source_type character varying(32) not null,
  source_id uuid not null,
  event_code character varying(32) not null,
  journal_id uuid not null,
  idempotency_key uuid not null,
  source_reference character varying(120),
  source_currency_code character varying(3),
  source_amount numeric(20,4),
  linked_by uuid not null,
  linked_at timestamp with time zone not null default now(),
  constraint subledger_posting_links_check CHECK (((((source_type)::text = 'CUSTOMER_INVOICE'::text) AND ((event_code)::text = 'INVOICE_ISSUED'::text)) OR (((source_type)::text = 'CUSTOMER_PAYMENT'::text) AND ((event_code)::text = 'PAYMENT_RECEIVED'::text)) OR (((source_type)::text = 'SUPPLIER_BILL'::text) AND ((event_code)::text = 'BILL_APPROVED'::text)) OR (((source_type)::text = 'SUPPLIER_PAYMENT'::text) AND ((event_code)::text = 'PAYMENT_PAID'::text)) OR (((source_type)::text = 'INVENTORY_MOVEMENT'::text) AND ((event_code)::text = 'MOVEMENT_POSTED'::text)))),
  constraint subledger_posting_links_idempotency_key_key UNIQUE (idempotency_key),
  constraint subledger_posting_links_journal_id_fkey FOREIGN KEY (journal_id) REFERENCES finance.journal_entries(journal_id) ON DELETE RESTRICT,
  constraint subledger_posting_links_journal_id_key UNIQUE (journal_id),
  constraint subledger_posting_links_ledger_book_id_fkey FOREIGN KEY (ledger_book_id) REFERENCES finance.ledger_books(ledger_book_id) ON DELETE RESTRICT,
  constraint subledger_posting_links_ledger_book_id_source_type_source_i_key UNIQUE (ledger_book_id, source_type, source_id, event_code),
  constraint subledger_posting_links_linked_by_fkey FOREIGN KEY (linked_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint subledger_posting_links_pkey PRIMARY KEY (subledger_posting_link_id),
  constraint subledger_posting_links_source_amount_check CHECK (((source_amount IS NULL) OR (source_amount >= (0)::numeric))),
  constraint subledger_posting_links_source_currency_code_fkey FOREIGN KEY (source_currency_code) REFERENCES core.currencies(currency_code) ON DELETE RESTRICT,
  constraint subledger_posting_links_source_type_check CHECK (((source_type)::text = ANY ((ARRAY['CUSTOMER_INVOICE'::character varying, 'CUSTOMER_PAYMENT'::character varying, 'SUPPLIER_BILL'::character varying, 'SUPPLIER_PAYMENT'::character varying, 'INVENTORY_MOVEMENT'::character varying])::text[]))));

create table finance.subledger_posting_events (subledger_posting_event_id uuid not null default gen_random_uuid(),
  subledger_posting_link_id uuid not null,
  event_type character varying(32) not null,
  event_data jsonb not null default '{}'::jsonb,
  actor_id uuid not null,
  occurred_at timestamp with time zone not null default now(),
  constraint subledger_posting_events_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint subledger_posting_events_pkey PRIMARY KEY (subledger_posting_event_id),
  constraint subledger_posting_events_subledger_posting_link_id_fkey FOREIGN KEY (subledger_posting_link_id) REFERENCES finance.subledger_posting_links(subledger_posting_link_id) ON DELETE RESTRICT);

CREATE INDEX subledger_posting_ledger_idx ON finance.subledger_posting_links USING btree (ledger_book_id, linked_at);
CREATE INDEX subledger_posting_source_idx ON finance.subledger_posting_links USING btree (source_type, source_id, event_code);

CREATE OR REPLACE FUNCTION finance.link_posted_subledger_journal(p_ledger_book_id uuid, p_source_type character varying, p_source_id uuid, p_event_code character varying, p_journal_id uuid, p_idempotency_key uuid, p_actor_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare j finance.journal_entries%rowtype; b finance.ledger_books%rowtype;
 v_existing finance.subledger_posting_links%rowtype;
 v_currency varchar(3); v_amount numeric(20,4); v_reference varchar(120);
 v_org_id uuid; v_status varchar(32); v_link_id uuid;
begin
 if p_ledger_book_id is null or p_source_id is null or p_journal_id is null or p_idempotency_key is null
  or p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id) then
  raise exception 'Ledger, source, journal, idempotency key and valid actor are required';
 end if;
 if not ((p_source_type='CUSTOMER_INVOICE' and p_event_code='INVOICE_ISSUED')
  or (p_source_type='CUSTOMER_PAYMENT' and p_event_code='PAYMENT_RECEIVED')
  or (p_source_type='SUPPLIER_BILL' and p_event_code='BILL_APPROVED')
  or (p_source_type='SUPPLIER_PAYMENT' and p_event_code='PAYMENT_PAID')
  or (p_source_type='INVENTORY_MOVEMENT' and p_event_code='MOVEMENT_POSTED')) then
  raise exception 'Unsupported source and event combination';
 end if;
 select * into v_existing from finance.subledger_posting_links where idempotency_key=p_idempotency_key;
 if found then
  if v_existing.ledger_book_id<>p_ledger_book_id or v_existing.source_type<>p_source_type or
   v_existing.source_id<>p_source_id or v_existing.event_code<>p_event_code or v_existing.journal_id<>p_journal_id then
   raise exception 'Idempotency key reused with different source posting data';
  end if;
  return v_existing.subledger_posting_link_id;
 end if;
 select * into b from finance.ledger_books where ledger_book_id=p_ledger_book_id and book_status='ACTIVE' for update;
 if not found then raise exception 'Active ledger book not found'; end if;
 select * into j from finance.journal_entries where journal_id=p_journal_id and ledger_book_id=p_ledger_book_id for update;
 if not found or j.journal_status<>'POSTED' or j.journal_source<>'SYSTEM_ADJUSTMENT' then
  raise exception 'A POSTED system-generated journal in the selected ledger book is required';
 end if;

 if p_source_type='CUSTOMER_INVOICE' then
  select organisation_id,currency_code,grand_total,invoice_number,invoice_status
   into v_org_id,v_currency,v_amount,v_reference,v_status
   from sales.customer_invoices where customer_invoice_id=p_source_id for update;
 elsif p_source_type='CUSTOMER_PAYMENT' then
  select organisation_id,currency_code,payment_amount,receipt_number,payment_status
   into v_org_id,v_currency,v_amount,v_reference,v_status
   from sales.customer_payments where customer_payment_id=p_source_id for update;
 elsif p_source_type='SUPPLIER_BILL' then
  select supplier_organisation_id,currency_code,bill_total,supplier_bill_number,bill_status
   into v_org_id,v_currency,v_amount,v_reference,v_status
   from procurement.supplier_bills where supplier_bill_id=p_source_id for update;
 elsif p_source_type='SUPPLIER_PAYMENT' then
  select supplier_organisation_id,currency_code,payment_amount,payment_number,payment_status
   into v_org_id,v_currency,v_amount,v_reference,v_status
   from finance.supplier_payments where supplier_payment_id=p_source_id for update;
 else
  select null,null,null,movement_number,movement_status
   into v_org_id,v_currency,v_amount,v_reference,v_status
   from inventory.inventory_movements where inventory_movement_id=p_source_id for update;
 end if;
 if not found then raise exception 'Source transaction not found'; end if;
 if p_source_type='CUSTOMER_INVOICE' and v_status<>'ISSUED' then raise exception 'Only issued customer invoices can be posted'; end if;
 if p_source_type='CUSTOMER_PAYMENT' and v_status<>'RECEIVED' then raise exception 'Only received customer payments can be posted'; end if;
 if p_source_type='SUPPLIER_BILL' and v_status not in ('APPROVED','PARTIALLY_PAID','PAID','DISPUTED') then raise exception 'Supplier bill is not approved for posting'; end if;
 if p_source_type='SUPPLIER_PAYMENT' and v_status<>'PAID' then raise exception 'Only paid supplier payments can be posted'; end if;
 if p_source_type='INVENTORY_MOVEMENT' and v_status<>'POSTED' then raise exception 'Only posted inventory movements can be posted'; end if;
 if v_org_id is not null and v_org_id<>b.organisation_id then raise exception 'Source organisation does not match ledger book'; end if;

 insert into finance.subledger_posting_links(ledger_book_id,source_type,source_id,event_code,journal_id,idempotency_key,
  source_reference,source_currency_code,source_amount,linked_by)
 values(p_ledger_book_id,p_source_type,p_source_id,p_event_code,p_journal_id,p_idempotency_key,v_reference,v_currency,v_amount,p_actor_id)
 returning subledger_posting_link_id into v_link_id;
 insert into finance.subledger_posting_events(subledger_posting_link_id,event_type,event_data,actor_id)
 values(v_link_id,'LINKED',jsonb_build_object('source_type',p_source_type,'source_id',p_source_id,
  'event_code',p_event_code,'journal_id',p_journal_id,'source_reference',v_reference,'source_amount',v_amount),p_actor_id);
 return v_link_id;
end $function$


create or replace view finance.subledger_posting_register as  SELECT l.subledger_posting_link_id,
    l.ledger_book_id,
    l.source_type,
    l.source_id,
    l.event_code,
    l.source_reference,
    l.source_currency_code,
    l.source_amount,
    l.journal_id,
    j.journal_number,
    j.journal_date,
    j.journal_status,
    l.linked_by,
    l.linked_at
   FROM finance.subledger_posting_links l
     JOIN finance.journal_entries j ON j.journal_id = l.journal_id;;

alter table finance.subledger_posting_links enable row level security;
alter table finance.subledger_posting_events enable row level security;
revoke all on finance.subledger_posting_links,finance.subledger_posting_events,finance.subledger_posting_register from public,anon,authenticated;
grant select,insert,update,delete on finance.subledger_posting_links,finance.subledger_posting_events to service_role;
grant select on finance.subledger_posting_register to service_role;
revoke all on function finance.link_posted_subledger_journal(uuid,character varying,uuid,character varying,uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function finance.link_posted_subledger_journal(uuid,character varying,uuid,character varying,uuid,uuid,uuid) to service_role;