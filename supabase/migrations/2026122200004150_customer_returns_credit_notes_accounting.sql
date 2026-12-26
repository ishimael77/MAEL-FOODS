-- MAEL FOODS | Migration 0041
-- Customer returns, inspection outcomes and credit notes against original invoice values.

insert into finance.account_mapping_roles(
 account_role_code,account_role_name,expected_account_type,role_description,is_active
) values(
 'SALES_RETURNS','Sales Returns and Allowances','REVENUE',
 'Contra-revenue account for approved customer returns and sales allowances.',true
) on conflict(account_role_code) do update
set account_role_name=excluded.account_role_name,
 expected_account_type=excluded.expected_account_type,
 role_description=excluded.role_description,is_active=true;

alter table finance.subledger_journal_build_requests
 drop constraint if exists subledger_journal_build_requests_source_type_check;
alter table finance.subledger_journal_build_requests
 drop constraint if exists subledger_build_source_event_check;
alter table finance.subledger_journal_build_requests
 add constraint subledger_build_source_event_check
 check (
  (source_type='CUSTOMER_INVOICE' and event_code='INVOICE_ISSUED') or
  (source_type='CUSTOMER_PAYMENT' and event_code in ('PAYMENT_RECEIVED','PAYMENT_REVERSED')) or
  (source_type='CUSTOMER_RECEIPT_SETTLEMENT' and event_code='SETTLEMENT_POSTED') or
  (source_type='CUSTOMER_REFUND' and event_code='REFUND_APPROVED') or
  (source_type='CUSTOMER_REFUND_DISBURSEMENT' and event_code='DISBURSEMENT_POSTED') or
  (source_type='CUSTOMER_CREDIT_NOTE' and event_code='CREDIT_NOTE_ISSUED') or
  (source_type='SUPPLIER_BILL' and event_code in ('BILL_APPROVED','BILL_APPROVED_GRNI')) or
  (source_type='SUPPLIER_PAYMENT' and event_code='PAYMENT_PAID') or
  (source_type='INVENTORY_MOVEMENT' and event_code='MOVEMENT_POSTED') or
  (source_type='CUSTOMER_PAYMENT_ALLOCATION' and event_code in ('ALLOCATION_POSTED','ALLOCATION_REVERSED')) or
  (source_type='SUPPLIER_PAYMENT_ALLOCATION' and event_code in ('ALLOCATION_POSTED','ALLOCATION_REVERSED')) or
  (source_type='SUPPLIER_ADVANCE_ALLOCATION' and event_code in ('ALLOCATION_POSTED','ALLOCATION_REVERSED'))
 );
alter table finance.subledger_journal_build_requests
 add constraint subledger_journal_build_requests_source_type_check
 check (
  (source_type='CUSTOMER_INVOICE' and event_code='INVOICE_ISSUED') or
  (source_type='CUSTOMER_PAYMENT' and event_code in ('PAYMENT_RECEIVED','PAYMENT_REVERSED')) or
  (source_type='CUSTOMER_RECEIPT_SETTLEMENT' and event_code='SETTLEMENT_POSTED') or
  (source_type='CUSTOMER_REFUND' and event_code='REFUND_APPROVED') or
  (source_type='CUSTOMER_REFUND_DISBURSEMENT' and event_code='DISBURSEMENT_POSTED') or
  (source_type='CUSTOMER_CREDIT_NOTE' and event_code='CREDIT_NOTE_ISSUED') or
  (source_type='SUPPLIER_BILL' and event_code in ('BILL_APPROVED','BILL_APPROVED_GRNI')) or
  (source_type='SUPPLIER_PAYMENT' and event_code='PAYMENT_PAID') or
  (source_type='INVENTORY_MOVEMENT' and event_code='MOVEMENT_POSTED') or
  (source_type='CUSTOMER_PAYMENT_ALLOCATION' and event_code in ('ALLOCATION_POSTED','ALLOCATION_REVERSED')) or
  (source_type='SUPPLIER_PAYMENT_ALLOCATION' and event_code in ('ALLOCATION_POSTED','ALLOCATION_REVERSED')) or
  (source_type='SUPPLIER_ADVANCE_ALLOCATION' and event_code in ('ALLOCATION_POSTED','ALLOCATION_REVERSED'))
 );

create table sales.customer_returns(
 customer_return_id uuid primary key default gen_random_uuid(),
 return_number varchar(80) not null unique,
 customer_invoice_id uuid not null references sales.customer_invoices(customer_invoice_id),
 return_date date not null,
 return_reason text not null,
 return_status varchar(24) not null default 'REQUESTED'
  check(return_status in ('REQUESTED','RECEIVED','INSPECTED','PARTIALLY_ACCEPTED','ACCEPTED','REJECTED','CREDITED','CANCELLED')),
 received_by uuid references identity.profiles(user_id),
 received_at timestamptz,
 created_by uuid not null references identity.profiles(user_id),
 created_at timestamptz not null default now(),
 idempotency_key uuid not null unique,
 request_fingerprint text not null,
 constraint ck_customer_return_receipt check(
  (return_status in ('RECEIVED','INSPECTED','PARTIALLY_ACCEPTED','ACCEPTED','REJECTED','CREDITED')
   and received_by is not null and received_at is not null)
  or return_status in ('REQUESTED','CANCELLED')
 )
);

create table sales.customer_return_lines(
 customer_return_line_id uuid primary key default gen_random_uuid(),
 customer_return_id uuid not null references sales.customer_returns(customer_return_id),
 customer_invoice_line_id uuid not null references sales.customer_invoice_lines(customer_invoice_line_id),
 line_number integer not null,
 requested_quantity numeric(20,6) not null check(requested_quantity>0),
 accepted_quantity numeric(20,6) not null default 0 check(accepted_quantity>=0),
 rejected_quantity numeric(20,6) not null default 0 check(rejected_quantity>=0),
 inspection_condition varchar(32),
 inventory_disposition varchar(32)
  check(inventory_disposition in ('QUARANTINE_FOR_REVIEW','RESTOCK_AFTER_QA','RETURN_TO_SUPPLIER','WRITE_OFF','NOT_RETURNED_TO_STOCK')),
 inspection_notes text,
 inspected_by uuid references identity.profiles(user_id),
 inspected_at timestamptz,
 created_at timestamptz not null default now(),
 constraint uq_customer_return_line_number unique(customer_return_id,line_number),
 constraint ck_return_line_decision check(
  accepted_quantity+rejected_quantity<=requested_quantity and
  ((inspected_at is null and inspected_by is null and accepted_quantity=0 and rejected_quantity=0
    and inventory_disposition is null)
   or (inspected_at is not null and inspected_by is not null
    and accepted_quantity+rejected_quantity=requested_quantity
    and inventory_disposition is not null))
 )
);

create table sales.customer_return_events(
 event_id uuid primary key default gen_random_uuid(),
 customer_return_id uuid not null references sales.customer_returns(customer_return_id),
 customer_return_line_id uuid references sales.customer_return_lines(customer_return_line_id),
 event_type varchar(48) not null,
 event_data jsonb not null default '{}'::jsonb,
 actor_id uuid not null references identity.profiles(user_id),
 occurred_at timestamptz not null default now()
);

create table sales.customer_credit_notes(
 customer_credit_note_id uuid primary key default gen_random_uuid(),
 credit_note_number varchar(80) not null unique,
 customer_invoice_id uuid not null references sales.customer_invoices(customer_invoice_id),
 customer_return_id uuid not null references sales.customer_returns(customer_return_id),
 organisation_id uuid not null references org.organisations(organisation_id),
 currency_code varchar(3) not null references core.currencies(currency_code),
 credit_note_date date not null,
 subtotal numeric(20,4) not null check(subtotal>=0),
 discount_total numeric(20,4) not null default 0 check(discount_total>=0),
 tax_total numeric(20,4) not null default 0 check(tax_total>=0),
 grand_total numeric(20,4) not null check(grand_total>0),
 credit_note_status varchar(20) not null default 'DRAFT'
  check(credit_note_status in ('DRAFT','ISSUED','VOIDED')),
 reason text not null,
 created_by uuid not null references identity.profiles(user_id),
 created_at timestamptz not null default now(),
 issued_by uuid references identity.profiles(user_id),
 issued_at timestamptz,
 voided_by uuid references identity.profiles(user_id),
 voided_at timestamptz,
 void_reason text,
 constraint uq_credit_note_return unique(customer_return_id),
 constraint ck_credit_note_issued check(
  (credit_note_status='ISSUED' and issued_by is not null and issued_at is not null)
  or credit_note_status<>'ISSUED'
 ),
 constraint ck_credit_note_void check(
  (credit_note_status='VOIDED' and voided_by is not null and voided_at is not null
    and nullif(btrim(void_reason),'') is not null)
  or (credit_note_status<>'VOIDED' and voided_by is null and voided_at is null)
 )
);

create table sales.customer_credit_note_lines(
 customer_credit_note_line_id uuid primary key default gen_random_uuid(),
 customer_credit_note_id uuid not null references sales.customer_credit_notes(customer_credit_note_id),
 customer_return_line_id uuid not null references sales.customer_return_lines(customer_return_line_id),
 customer_invoice_line_id uuid not null references sales.customer_invoice_lines(customer_invoice_line_id),
 line_number integer not null,
 credited_quantity numeric(20,6) not null check(credited_quantity>0),
 subtotal numeric(20,4) not null check(subtotal>=0),
 discount_amount numeric(20,4) not null default 0 check(discount_amount>=0),
 tax_amount numeric(20,4) not null default 0 check(tax_amount>=0),
 line_total numeric(20,4) not null check(line_total>0),
 created_at timestamptz not null default now(),
 constraint uq_credit_note_line_number unique(customer_credit_note_id,line_number),
 constraint uq_credit_note_return_line unique(customer_return_line_id)
);

create table sales.customer_credit_note_events(
 event_id uuid primary key default gen_random_uuid(),
 customer_credit_note_id uuid not null references sales.customer_credit_notes(customer_credit_note_id),
 event_type varchar(48) not null,
 event_data jsonb not null default '{}'::jsonb,
 actor_id uuid not null references identity.profiles(user_id),
 occurred_at timestamptz not null default now()
);

create index ix_customer_returns_invoice on sales.customer_returns(customer_invoice_id,return_status);
create index ix_return_lines_invoice_line on sales.customer_return_lines(customer_invoice_line_id);
create index ix_credit_notes_invoice on sales.customer_credit_notes(customer_invoice_id,credit_note_status);

alter table sales.customer_returns enable row level security;
alter table sales.customer_return_lines enable row level security;
alter table sales.customer_return_events enable row level security;
alter table sales.customer_credit_notes enable row level security;
alter table sales.customer_credit_note_lines enable row level security;
alter table sales.customer_credit_note_events enable row level security;
revoke all on sales.customer_returns,sales.customer_return_lines,sales.customer_return_events,
 sales.customer_credit_notes,sales.customer_credit_note_lines,sales.customer_credit_note_events
 from anon,authenticated;
grant all on sales.customer_returns,sales.customer_return_lines,sales.customer_return_events,
 sales.customer_credit_notes,sales.customer_credit_note_lines,sales.customer_credit_note_events
 to service_role;

create or replace function sales.create_customer_return(
 p_return_number varchar,
 p_customer_invoice_id uuid,
 p_return_date date,
 p_return_reason text,
 p_lines jsonb,
 p_idempotency_key uuid,
 p_actor_id uuid
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare
 v_invoice sales.customer_invoices%rowtype;
 v_existing sales.customer_returns%rowtype;
 v_line jsonb;
 v_invoice_line sales.customer_invoice_lines%rowtype;
 v_line_number integer:=0;
 v_qty numeric(20,6);
 v_already_returned numeric(20,6);
 v_id uuid;
 v_fingerprint text;
begin
 if nullif(btrim(p_return_number),'') is null or p_customer_invoice_id is null
  or p_return_date is null or nullif(btrim(p_return_reason),'') is null
  or p_lines is null or jsonb_typeof(p_lines)<>'array' or jsonb_array_length(p_lines)=0
  or p_idempotency_key is null or p_actor_id is null then
  raise exception 'Return number, invoice, date, reason, return lines, idempotency key and actor are required';
 end if;
 if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
 v_fingerprint:=md5(concat_ws('|',btrim(p_return_number),p_customer_invoice_id,p_return_date,
  btrim(p_return_reason),p_lines::text,p_actor_id));
 select * into v_existing from sales.customer_returns where idempotency_key=p_idempotency_key for update;
 if found then
  if v_existing.request_fingerprint<>v_fingerprint then raise exception 'Idempotency key reused with different return data'; end if;
  return v_existing.customer_return_id;
 end if;
 select * into v_invoice from sales.customer_invoices
  where customer_invoice_id=p_customer_invoice_id for update;
 if not found or v_invoice.invoice_status<>'ISSUED' or v_invoice.voided_at is not null then
  raise exception 'Returns require an issued, non-voided customer invoice';
 end if;
 insert into sales.customer_returns(return_number,customer_invoice_id,return_date,return_reason,
  created_by,idempotency_key,request_fingerprint)
 values(btrim(p_return_number),p_customer_invoice_id,p_return_date,btrim(p_return_reason),
  p_actor_id,p_idempotency_key,v_fingerprint) returning customer_return_id into v_id;

 for v_line in select value from jsonb_array_elements(p_lines) loop
  v_line_number:=v_line_number+1;
  if nullif(v_line->>'invoice_line_id','') is null or nullif(v_line->>'quantity','') is null then
   raise exception 'Each return line requires invoice_line_id and quantity';
  end if;
  begin v_qty:=(v_line->>'quantity')::numeric; exception when others then raise exception 'Invalid return quantity'; end;
  if v_qty<=0 then raise exception 'Return quantities must be positive'; end if;
  select * into v_invoice_line from sales.customer_invoice_lines
   where customer_invoice_line_id=(v_line->>'invoice_line_id')::uuid
    and customer_invoice_id=p_customer_invoice_id for update;
  if not found then raise exception 'Return line must reference a line on the selected invoice'; end if;
  select coalesce(sum(case when rl.inspected_at is null then rl.requested_quantity else rl.accepted_quantity end),0)
   into v_already_returned
   from sales.customer_return_lines rl join sales.customer_returns r using(customer_return_id)
   where rl.customer_invoice_line_id=v_invoice_line.customer_invoice_line_id
    and r.return_status<>'CANCELLED';
  if v_already_returned+v_qty>v_invoice_line.invoiced_quantity then
   raise exception 'Cumulative return quantity exceeds the invoiced quantity for invoice line %',v_invoice_line.line_number;
  end if;
  insert into sales.customer_return_lines(customer_return_id,customer_invoice_line_id,
    line_number,requested_quantity)
  values(v_id,v_invoice_line.customer_invoice_line_id,v_line_number,v_qty);
 end loop;
 insert into sales.customer_return_events(customer_return_id,event_type,event_data,actor_id)
 values(v_id,'RETURN_REQUESTED',jsonb_build_object('invoice_id',p_customer_invoice_id,
  'line_count',v_line_number,'reason',btrim(p_return_reason)),p_actor_id);
 return v_id;
end;
$$;

create or replace function sales.receive_customer_return(
 p_customer_return_id uuid,p_actor_id uuid,p_evidence_reference text
) returns void
language plpgsql security definer set search_path=''
as $$
declare v_return sales.customer_returns%rowtype;
begin
 if p_customer_return_id is null or p_actor_id is null or nullif(btrim(p_evidence_reference),'') is null then
  raise exception 'Return, receiving actor and evidence reference are required';
 end if;
 if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid receiving actor required'; end if;
 select * into v_return from sales.customer_returns where customer_return_id=p_customer_return_id for update;
 if not found or v_return.return_status<>'REQUESTED' then raise exception 'Only a requested return can be received'; end if;
 update sales.customer_returns set return_status='RECEIVED',received_by=p_actor_id,received_at=now()
 where customer_return_id=p_customer_return_id;
 insert into sales.customer_return_events(customer_return_id,event_type,event_data,actor_id)
 values(p_customer_return_id,'RETURN_RECEIVED',jsonb_build_object('evidence_reference',btrim(p_evidence_reference)),p_actor_id);
end;
$$;

create or replace function sales.inspect_customer_return_line(
 p_customer_return_line_id uuid,
 p_accepted_quantity numeric,
 p_rejected_quantity numeric,
 p_inventory_disposition varchar,
 p_inspection_notes text,
 p_actor_id uuid
) returns void
language plpgsql security definer set search_path=''
as $$
declare
 v_line sales.customer_return_lines%rowtype;
 v_return sales.customer_returns%rowtype;
begin
 if p_customer_return_line_id is null or p_accepted_quantity is null or p_rejected_quantity is null
  or p_accepted_quantity<0 or p_rejected_quantity<0 or p_actor_id is null
  or p_inventory_disposition not in ('QUARANTINE_FOR_REVIEW','RESTOCK_AFTER_QA','RETURN_TO_SUPPLIER','WRITE_OFF','NOT_RETURNED_TO_STOCK') then
  raise exception 'Valid return line, nonnegative quantities, disposition and inspector are required';
 end if;
 if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid inspector required'; end if;
 select * into v_line from sales.customer_return_lines
  where customer_return_line_id=p_customer_return_line_id for update;
 if not found or v_line.inspected_at is not null then raise exception 'Return line not found or already inspected'; end if;
 select * into v_return from sales.customer_returns
  where customer_return_id=v_line.customer_return_id for update;
 if not found or v_return.return_status not in ('RECEIVED','INSPECTED') then raise exception 'Return must be received before inspection'; end if;
 if p_accepted_quantity+p_rejected_quantity<>v_line.requested_quantity then
  raise exception 'Accepted plus rejected quantity must equal the received return quantity';
 end if;
 if p_accepted_quantity=0 and p_inventory_disposition<>'NOT_RETURNED_TO_STOCK' then
  raise exception 'A fully rejected return cannot be assigned an inventory disposition';
 end if;
 update sales.customer_return_lines set accepted_quantity=p_accepted_quantity,
  rejected_quantity=p_rejected_quantity,inventory_disposition=p_inventory_disposition,
  inspection_notes=p_inspection_notes,inspected_by=p_actor_id,inspected_at=now()
 where customer_return_line_id=p_customer_return_line_id;
 if exists(select 1 from sales.customer_return_lines
  where customer_return_id=v_return.customer_return_id and inspected_at is null) then
  update sales.customer_returns set return_status='RECEIVED' where customer_return_id=v_return.customer_return_id;
 else
  update sales.customer_returns set return_status=case
   when (select coalesce(sum(accepted_quantity),0) from sales.customer_return_lines where customer_return_id=v_return.customer_return_id)=0 then 'REJECTED'
   when (select coalesce(sum(rejected_quantity),0) from sales.customer_return_lines where customer_return_id=v_return.customer_return_id)=0 then 'ACCEPTED'
   else 'PARTIALLY_ACCEPTED' end
  where customer_return_id=v_return.customer_return_id;
 end if;
 insert into sales.customer_return_events(customer_return_id,customer_return_line_id,event_type,event_data,actor_id)
 values(v_return.customer_return_id,p_customer_return_line_id,'RETURN_LINE_INSPECTED',
  jsonb_build_object('accepted_quantity',p_accepted_quantity,'rejected_quantity',p_rejected_quantity,
   'inventory_disposition',p_inventory_disposition,'notes',p_inspection_notes),p_actor_id);
end;
$$;

create or replace function sales.create_customer_credit_note_from_return(
 p_customer_return_id uuid,
 p_credit_note_number varchar,
 p_credit_note_date date,
 p_actor_id uuid
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare
 v_return sales.customer_returns%rowtype;
 v_invoice sales.customer_invoices%rowtype;
 v_line sales.customer_return_lines%rowtype;
 v_invoice_line sales.customer_invoice_lines%rowtype;
 v_id uuid;
 v_subtotal numeric(20,4):=0;
 v_discount numeric(20,4):=0;
 v_tax numeric(20,4):=0;
 v_total numeric(20,4):=0;
 v_n integer:=0;
 v_line_subtotal numeric(20,4);
 v_line_discount numeric(20,4);
 v_line_tax numeric(20,4);
 v_line_total numeric(20,4);
begin
 if p_customer_return_id is null or nullif(btrim(p_credit_note_number),'') is null
  or p_credit_note_date is null or p_actor_id is null then
  raise exception 'Accepted return, credit note number/date and actor are required';
 end if;
 if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
 select * into v_return from sales.customer_returns where customer_return_id=p_customer_return_id for update;
 if not found or v_return.return_status not in ('ACCEPTED','PARTIALLY_ACCEPTED') then
  raise exception 'Only fully inspected accepted or partially accepted returns can be credited';
 end if;
 if exists(select 1 from sales.customer_credit_notes where customer_return_id=p_customer_return_id) then
  raise exception 'This return already has a credit note';
 end if;
 select * into v_invoice from sales.customer_invoices where customer_invoice_id=v_return.customer_invoice_id for update;
 if not found or v_invoice.invoice_status<>'ISSUED' or v_invoice.voided_at is not null then
  raise exception 'Credit note requires the original issued invoice';
 end if;
 for v_line in select * from sales.customer_return_lines
  where customer_return_id=p_customer_return_id and accepted_quantity>0 order by line_number for update loop
  select * into v_invoice_line from sales.customer_invoice_lines
   where customer_invoice_line_id=v_line.customer_invoice_line_id;
  v_line_subtotal:=round(v_invoice_line.subtotal*v_line.accepted_quantity/v_invoice_line.invoiced_quantity,4);
  v_line_discount:=round(v_invoice_line.discount_amount*v_line.accepted_quantity/v_invoice_line.invoiced_quantity,4);
  v_line_tax:=round(v_invoice_line.tax_amount*v_line.accepted_quantity/v_invoice_line.invoiced_quantity,4);
  v_line_total:=v_line_subtotal-v_line_discount+v_line_tax;
  if v_line_total<=0 then raise exception 'Calculated credit note line must be positive'; end if;
  v_n:=v_n+1;
  v_subtotal:=v_subtotal+v_line_subtotal;
  v_discount:=v_discount+v_line_discount;
  v_tax:=v_tax+v_line_tax;
  v_total:=v_total+v_line_total;
 end loop;
 if v_total<=0 then raise exception 'No accepted quantity is eligible for credit'; end if;
 insert into sales.customer_credit_notes(
  credit_note_number,customer_invoice_id,customer_return_id,organisation_id,currency_code,
  credit_note_date,subtotal,discount_total,tax_total,grand_total,reason,created_by
 ) values(btrim(p_credit_note_number),v_invoice.customer_invoice_id,p_customer_return_id,
  v_invoice.organisation_id,v_invoice.currency_code,p_credit_note_date,
  v_subtotal,v_discount,v_tax,v_total,v_return.return_reason,p_actor_id)
 returning customer_credit_note_id into v_id;
 -- Credit-note lines are inserted only after the header exists.
 v_n:=0;
 for v_line in select * from sales.customer_return_lines
  where customer_return_id=p_customer_return_id and accepted_quantity>0 order by line_number loop
  select * into v_invoice_line from sales.customer_invoice_lines
   where customer_invoice_line_id=v_line.customer_invoice_line_id;
  v_line_subtotal:=round(v_invoice_line.subtotal*v_line.accepted_quantity/v_invoice_line.invoiced_quantity,4);
  v_line_discount:=round(v_invoice_line.discount_amount*v_line.accepted_quantity/v_invoice_line.invoiced_quantity,4);
  v_line_tax:=round(v_invoice_line.tax_amount*v_line.accepted_quantity/v_invoice_line.invoiced_quantity,4);
  v_line_total:=v_line_subtotal-v_line_discount+v_line_tax;
  v_n:=v_n+1;
  insert into sales.customer_credit_note_lines(
   customer_credit_note_id,customer_return_line_id,customer_invoice_line_id,
   line_number,credited_quantity,subtotal,discount_amount,tax_amount,line_total
  ) values(v_id,v_line.customer_return_line_id,v_invoice_line.customer_invoice_line_id,
   v_n,v_line.accepted_quantity,v_line_subtotal,v_line_discount,v_line_tax,v_line_total);
 end loop;
 insert into sales.customer_credit_note_events(customer_credit_note_id,event_type,event_data,actor_id)
 values(v_id,'CREDIT_NOTE_DRAFTED',jsonb_build_object('return_id',p_customer_return_id,
  'invoice_id',v_invoice.customer_invoice_id,'grand_total',v_total),p_actor_id);
 return v_id;
end;
$$;

create or replace function sales.issue_customer_credit_note(
 p_customer_credit_note_id uuid,p_actor_id uuid
) returns void
language plpgsql security definer set search_path=''
as $$
declare
 v_note sales.customer_credit_notes%rowtype;
 v_subtotal numeric(20,4);
 v_discount numeric(20,4);
 v_tax numeric(20,4);
 v_total numeric(20,4);
begin
 if p_customer_credit_note_id is null or p_actor_id is null then raise exception 'Credit note and issuer are required'; end if;
 if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid issuer required'; end if;
 select * into v_note from sales.customer_credit_notes where customer_credit_note_id=p_customer_credit_note_id for update;
 if not found or v_note.credit_note_status<>'DRAFT' then raise exception 'Only a draft credit note can be issued'; end if;
 if v_note.created_by=p_actor_id then raise exception 'Credit note preparer cannot approve and issue their own credit note'; end if;
 select coalesce(sum(subtotal),0),coalesce(sum(discount_amount),0),
  coalesce(sum(tax_amount),0),coalesce(sum(line_total),0)
 into v_subtotal,v_discount,v_tax,v_total
 from sales.customer_credit_note_lines where customer_credit_note_id=p_customer_credit_note_id;
 if v_subtotal<>v_note.subtotal or v_discount<>v_note.discount_total
  or v_tax<>v_note.tax_total or v_total<>v_note.grand_total
  or v_total<>v_subtotal-v_discount+v_tax then
  raise exception 'Credit note lines do not reconcile to the header';
 end if;
 update sales.customer_credit_notes set credit_note_status='ISSUED',
  issued_by=p_actor_id,issued_at=now()
 where customer_credit_note_id=p_customer_credit_note_id;
 update sales.customer_returns set return_status='CREDITED'
 where customer_return_id=v_note.customer_return_id;
 insert into sales.customer_credit_note_events(customer_credit_note_id,event_type,event_data,actor_id)
 values(p_customer_credit_note_id,'CREDIT_NOTE_ISSUED',
  jsonb_build_object('credit_note_number',v_note.credit_note_number,'grand_total',v_note.grand_total),p_actor_id);
end;
$$;

create or replace function finance.build_customer_credit_note_journal_draft(
 p_ledger_book_id uuid,
 p_customer_credit_note_id uuid,
 p_journal_number varchar,
 p_exchange_rate numeric,
 p_idempotency_key uuid,
 p_actor_id uuid
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare
 v_note sales.customer_credit_notes%rowtype;
 v_lines jsonb;
 v_journal_id uuid;
 v_existing finance.subledger_journal_build_requests%rowtype;
begin
 if p_ledger_book_id is null or p_customer_credit_note_id is null
  or nullif(btrim(p_journal_number),'') is null or p_exchange_rate is null
  or p_exchange_rate<=0 or p_idempotency_key is null or p_actor_id is null then
  raise exception 'Ledger, credit note, journal number, positive FX, idempotency key and actor are required';
 end if;
 if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
 select * into v_note from sales.customer_credit_notes
  where customer_credit_note_id=p_customer_credit_note_id for update;
 if not found or v_note.credit_note_status<>'ISSUED' then raise exception 'Only issued credit notes can be journalised'; end if;
 if not exists(select 1 from finance.ledger_books b
  where b.ledger_book_id=p_ledger_book_id and b.organisation_id=v_note.organisation_id and b.book_status='ACTIVE') then
  raise exception 'Active ledger book must belong to the credit note organisation';
 end if;
 select * into v_existing from finance.subledger_journal_build_requests
  where ledger_book_id=p_ledger_book_id and source_type='CUSTOMER_CREDIT_NOTE'
   and source_id=p_customer_credit_note_id and event_code='CREDIT_NOTE_ISSUED' for update;
 if found then
  if v_existing.idempotency_key<>p_idempotency_key then raise exception 'Credit note already has a journal request with a different key'; end if;
  return v_existing.journal_id;
 end if;
 v_lines:=jsonb_build_array(
  jsonb_build_object('account_role_code','TRADE_RECEIVABLES',
   'description','Reduce customer receivable — credit note '||v_note.credit_note_number,
   'credit',v_note.grand_total),
  jsonb_build_object('account_role_code','SALES_RETURNS',
   'description','Sales returns and allowances — credit note '||v_note.credit_note_number,
   'debit',v_note.subtotal-v_note.discount_total)
 );
 if v_note.tax_total>0 then
  v_lines:=v_lines||jsonb_build_array(jsonb_build_object(
   'account_role_code','OUTPUT_TAX_PAYABLE',
   'description','Reverse output tax — credit note '||v_note.credit_note_number,
   'debit',v_note.tax_total));
 end if;
 v_journal_id:=finance.build_subledger_journal_draft(
  p_ledger_book_id,'CUSTOMER_CREDIT_NOTE',p_customer_credit_note_id,'CREDIT_NOTE_ISSUED',
  p_journal_number,v_note.credit_note_date,'Customer credit note '||v_note.credit_note_number,
  v_note.currency_code,p_exchange_rate,v_lines,p_idempotency_key,p_actor_id);
 insert into sales.customer_credit_note_events(
  customer_credit_note_id,event_type,event_data,actor_id
 ) values(p_customer_credit_note_id,'CREDIT_NOTE_JOURNAL_DRAFTED',
  jsonb_build_object('journal_id',v_journal_id),p_actor_id);
 return v_journal_id;
end;
$$;

create or replace function finance.build_subledger_journal_draft(
 p_ledger_book_id uuid,p_source_type varchar,p_source_id uuid,p_event_code varchar,
 p_journal_number varchar,p_journal_date date,p_description text,p_currency_code varchar,
 p_exchange_rate numeric,p_lines jsonb,p_idempotency_key uuid,p_actor_id uuid
) returns uuid
language plpgsql security definer set search_path=''
as $builder$
declare
 b finance.ledger_books%rowtype; fp finance.fiscal_periods%rowtype;
 existing finance.subledger_journal_build_requests%rowtype;
 jid uuid; line jsonb; role varchar(48); aid uuid;
 dr numeric(20,4); cr numeric(20,4);
 total_dr numeric(20,4):=0; total_cr numeric(20,4):=0;
 functional_dr numeric(20,4); functional_cr numeric(20,4);
 n integer:=0; fingerprint text; req_id uuid;
begin
 if p_ledger_book_id is null or p_source_id is null or p_idempotency_key is null or p_actor_id is null
  or p_journal_date is null or p_exchange_rate is null or p_exchange_rate<=0
  or nullif(btrim(p_journal_number),'') is null or nullif(btrim(p_description),'') is null
  or p_lines is null or jsonb_typeof(p_lines)<>'array' or jsonb_array_length(p_lines)<2 then
  raise exception 'Complete journal header, actor, idempotency key and at least two lines are required';
 end if;
 if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
 if not (
  (p_source_type='CUSTOMER_INVOICE' and p_event_code='INVOICE_ISSUED') or
  (p_source_type='CUSTOMER_PAYMENT' and p_event_code='PAYMENT_RECEIVED') or
  (p_source_type='CUSTOMER_REFUND' and p_event_code='REFUND_APPROVED') or
  (p_source_type='CUSTOMER_REFUND_DISBURSEMENT' and p_event_code='DISBURSEMENT_POSTED') or
  (p_source_type='CUSTOMER_CREDIT_NOTE' and p_event_code='CREDIT_NOTE_ISSUED') or
  (p_source_type='CUSTOMER_RECEIPT_SETTLEMENT' and p_event_code='SETTLEMENT_POSTED') or
  (p_source_type='SUPPLIER_BILL' and p_event_code in ('BILL_APPROVED','BILL_APPROVED_GRNI')) or
  (p_source_type='SUPPLIER_PAYMENT' and p_event_code='PAYMENT_PAID') or
  (p_source_type='INVENTORY_MOVEMENT' and p_event_code='MOVEMENT_POSTED') or
  (p_source_type='CUSTOMER_PAYMENT_ALLOCATION' and p_event_code in ('ALLOCATION_POSTED','ALLOCATION_REVERSED')) or
  (p_source_type='SUPPLIER_PAYMENT_ALLOCATION' and p_event_code in ('ALLOCATION_POSTED','ALLOCATION_REVERSED')) or
  (p_source_type='SUPPLIER_ADVANCE_ALLOCATION' and p_event_code in ('ALLOCATION_POSTED','ALLOCATION_REVERSED'))
 ) then raise exception 'Unsupported subledger source/event combination'; end if;
 if not exists(select 1 from core.currencies where currency_code=p_currency_code) then raise exception 'Unknown transaction currency'; end if;
 fingerprint:=md5(concat_ws('|',p_ledger_book_id::text,p_source_type,p_source_id::text,p_event_code,
  p_journal_number,p_journal_date::text,p_description,p_currency_code,p_exchange_rate::text,p_lines::text));
 select * into existing from finance.subledger_journal_build_requests
  where idempotency_key=p_idempotency_key for update;
 if found then
  if existing.request_fingerprint<>fingerprint then raise exception 'Idempotency key reused with different journal build data'; end if;
  return existing.journal_id;
 end if;
 select * into existing from finance.subledger_journal_build_requests
  where ledger_book_id=p_ledger_book_id and source_type=p_source_type
   and source_id=p_source_id and event_code=p_event_code for update;
 if found then raise exception 'This source event already has a journal build request'; end if;
 select * into b from finance.ledger_books where ledger_book_id=p_ledger_book_id and book_status='ACTIVE' for update;
 if not found then raise exception 'Active ledger book required'; end if;
 if p_currency_code=b.functional_currency_code and p_exchange_rate<>1 then raise exception 'Functional-currency journals must use exchange rate 1'; end if;
 select * into fp from finance.fiscal_periods where ledger_book_id=p_ledger_book_id
  and p_journal_date between start_date and end_date and period_status='OPEN' for update;
 if not found then raise exception 'OPEN fiscal period covering journal date required'; end if;
 for line in select value from jsonb_array_elements(p_lines) loop
  role:=line->>'account_role_code';
  if role is null or nullif(btrim(line->>'description'),'') is null then raise exception 'Each line requires account role and description'; end if;
  if (line?'debit')=(line?'credit') then raise exception 'Each line must contain exactly one debit or credit'; end if;
  dr:=coalesce((line->>'debit')::numeric,0); cr:=coalesce((line->>'credit')::numeric,0);
  if dr<0 or cr<0 or (dr=0 and cr=0) or (dr>0 and cr>0) then raise exception 'Line amount must be positive on exactly one side'; end if;
  aid:=finance.get_mapped_account(p_ledger_book_id,role,p_journal_date);
  functional_dr:=round(dr*p_exchange_rate,4); functional_cr:=round(cr*p_exchange_rate,4);
  total_dr:=total_dr+functional_dr; total_cr:=total_cr+functional_cr; n:=n+1;
 end loop;
 if total_dr=0 or total_dr<>total_cr then raise exception 'Journal unbalanced in functional currency: debit %, credit %',total_dr,total_cr; end if;
 insert into finance.journal_entries(ledger_book_id,fiscal_period_id,journal_number,journal_date,
  journal_description,journal_source,external_reference,journal_status,created_by)
 values(p_ledger_book_id,fp.fiscal_period_id,p_journal_number,p_journal_date,p_description,
  'SYSTEM_ADJUSTMENT',p_source_type||':'||p_source_id::text,'DRAFT',p_actor_id) returning journal_id into jid;
 n:=0;
 for line in select value from jsonb_array_elements(p_lines) loop
  role:=line->>'account_role_code'; dr:=coalesce((line->>'debit')::numeric,0); cr:=coalesce((line->>'credit')::numeric,0);
  aid:=finance.get_mapped_account(p_ledger_book_id,role,p_journal_date); n:=n+1;
  insert into finance.journal_lines(journal_id,ledger_book_id,line_number,account_id,line_description,
   debit_amount,credit_amount,original_currency_code,original_debit_amount,original_credit_amount,exchange_rate)
  values(jid,p_ledger_book_id,n,aid,line->>'description',round(dr*p_exchange_rate,4),
   round(cr*p_exchange_rate,4),p_currency_code,dr,cr,p_exchange_rate);
 end loop;
 insert into finance.subledger_journal_build_requests(idempotency_key,ledger_book_id,source_type,
  source_id,event_code,journal_id,request_fingerprint,requested_by)
 values(p_idempotency_key,p_ledger_book_id,p_source_type,p_source_id,p_event_code,jid,fingerprint,p_actor_id)
 returning build_request_id into req_id;
 insert into finance.subledger_journal_build_events(build_request_id,event_type,event_data,actor_id)
 values(req_id,'DRAFT_BUILT',jsonb_build_object('journal_id',jid,'source_type',p_source_type,
  'source_id',p_source_id,'event_code',p_event_code,'line_count',n,
  'functional_debit',total_dr,'functional_credit',total_cr),p_actor_id);
 return jid;
end;
$builder$;

revoke all on function sales.create_customer_return(varchar,uuid,date,text,jsonb,uuid,uuid) from public,anon,authenticated;
revoke all on function sales.receive_customer_return(uuid,uuid,text) from public,anon,authenticated;
revoke all on function sales.inspect_customer_return_line(uuid,numeric,numeric,varchar,text,uuid) from public,anon,authenticated;
revoke all on function sales.create_customer_credit_note_from_return(uuid,varchar,date,uuid) from public,anon,authenticated;
revoke all on function sales.issue_customer_credit_note(uuid,uuid) from public,anon,authenticated;
revoke all on function finance.build_customer_credit_note_journal_draft(uuid,uuid,varchar,numeric,uuid,uuid) from public,anon,authenticated;
grant execute on function sales.create_customer_return(varchar,uuid,date,text,jsonb,uuid,uuid) to service_role;
grant execute on function sales.receive_customer_return(uuid,uuid,text) to service_role;
grant execute on function sales.inspect_customer_return_line(uuid,numeric,numeric,varchar,text,uuid) to service_role;
grant execute on function sales.create_customer_credit_note_from_return(uuid,varchar,date,uuid) to service_role;
grant execute on function sales.issue_customer_credit_note(uuid,uuid) to service_role;
grant execute on function finance.build_customer_credit_note_journal_draft(uuid,uuid,varchar,numeric,uuid,uuid) to service_role;
