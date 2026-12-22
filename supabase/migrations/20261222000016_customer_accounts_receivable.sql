
begin;

create table sales.customer_payments (
  customer_payment_id uuid primary key default gen_random_uuid(),
  receipt_number varchar(50) not null unique,
  organisation_id uuid not null references org.organisations(organisation_id) on delete restrict,
  currency_code varchar(3) not null,
  payment_amount numeric(20,4) not null check (payment_amount > 0),
  payment_method varchar(30) not null check (payment_method in ('CASH','BANK_TRANSFER','MOBILE_MONEY','CARD','CHEQUE','OTHER')),
  payment_reference varchar(120),
  payment_date date not null default current_date,
  received_at timestamptz not null default now(),
  payment_status varchar(20) not null default 'RECEIVED'
    check (payment_status in ('RECEIVED','VOID')),
  notes text,
  received_by uuid not null references identity.profiles(user_id) on delete restrict,
  created_at timestamptz not null default now(),
  voided_at timestamptz,
  voided_by uuid references identity.profiles(user_id) on delete restrict,
  void_reason text,
  check ((payment_status <> 'VOID') or
    (voided_at is not null and voided_by is not null and nullif(btrim(void_reason),'') is not null))
);

create index customer_payments_customer_date_idx
  on sales.customer_payments(organisation_id,payment_date,payment_status);

create unique index customer_payments_method_reference_uq
  on sales.customer_payments(payment_method,payment_reference)
  where payment_reference is not null and payment_status='RECEIVED';

create table sales.customer_payment_allocations (
  customer_payment_allocation_id uuid primary key default gen_random_uuid(),
  customer_payment_id uuid not null references sales.customer_payments(customer_payment_id) on delete restrict,
  customer_invoice_id uuid not null references sales.customer_invoices(customer_invoice_id) on delete restrict,
  allocated_amount numeric(20,4) not null check (allocated_amount > 0),
  allocation_status varchar(20) not null default 'ACTIVE'
    check (allocation_status in ('ACTIVE','REVERSED')),
  allocated_by uuid not null references identity.profiles(user_id) on delete restrict,
  allocated_at timestamptz not null default now(),
  reversed_by uuid references identity.profiles(user_id) on delete restrict,
  reversed_at timestamptz,
  reversal_reason text,
  check ((allocation_status='ACTIVE' and reversed_at is null and reversed_by is null)
      or (allocation_status='REVERSED' and reversed_at is not null and reversed_by is not null
          and nullif(btrim(reversal_reason),'') is not null))
);

create index customer_payment_allocations_payment_idx
  on sales.customer_payment_allocations(customer_payment_id,allocation_status);
create index customer_payment_allocations_invoice_idx
  on sales.customer_payment_allocations(customer_invoice_id,allocation_status);

create table sales.customer_payment_requests (
  customer_payment_request_id uuid primary key default gen_random_uuid(),
  idempotency_key uuid not null unique,
  customer_payment_id uuid not null unique references sales.customer_payments(customer_payment_id) on delete restrict,
  requested_by uuid not null references identity.profiles(user_id) on delete restrict,
  requested_at timestamptz not null default now()
);

create table sales.customer_payment_events (
  customer_payment_event_id uuid primary key default gen_random_uuid(),
  customer_payment_id uuid not null references sales.customer_payments(customer_payment_id) on delete restrict,
  customer_payment_allocation_id uuid references sales.customer_payment_allocations(customer_payment_allocation_id) on delete restrict,
  event_type varchar(40) not null,
  actor_id uuid not null references identity.profiles(user_id) on delete restrict,
  event_at timestamptz not null default now(),
  reason text,
  event_data jsonb not null default '{}'::jsonb
);

create index customer_payment_events_payment_idx
  on sales.customer_payment_events(customer_payment_id,event_at);

create or replace view sales.customer_invoice_balances as
select
  ci.customer_invoice_id,
  ci.invoice_number,
  ci.sales_order_id,
  ci.organisation_id,
  ci.currency_code,
  ci.invoice_date,
  ci.due_date,
  ci.grand_total as invoice_total,
  coalesce(sum(cpa.allocated_amount) filter (
    where cpa.allocation_status='ACTIVE' and cp.payment_status='RECEIVED'
  ),0)::numeric(20,4) as amount_paid,
  (ci.grand_total - coalesce(sum(cpa.allocated_amount) filter (
    where cpa.allocation_status='ACTIVE' and cp.payment_status='RECEIVED'
  ),0))::numeric(20,4) as outstanding_amount,
  case
    when ci.invoice_status='VOID' then 'VOID'
    when ci.grand_total - coalesce(sum(cpa.allocated_amount) filter (
      where cpa.allocation_status='ACTIVE' and cp.payment_status='RECEIVED'
    ),0) <= 0 then 'PAID'
    when coalesce(sum(cpa.allocated_amount) filter (
      where cpa.allocation_status='ACTIVE' and cp.payment_status='RECEIVED'
    ),0) > 0 then 'PARTIALLY_PAID'
    else 'UNPAID'
  end as settlement_status
from sales.customer_invoices ci
left join sales.customer_payment_allocations cpa
  on cpa.customer_invoice_id=ci.customer_invoice_id
left join sales.customer_payments cp
  on cp.customer_payment_id=cpa.customer_payment_id
group by ci.customer_invoice_id;

create or replace view sales.customer_payment_balances as
select
  cp.customer_payment_id,
  cp.receipt_number,
  cp.organisation_id,
  cp.currency_code,
  cp.payment_amount,
  coalesce(sum(cpa.allocated_amount) filter (
    where cpa.allocation_status='ACTIVE'
  ),0)::numeric(20,4) as allocated_amount,
  (cp.payment_amount - coalesce(sum(cpa.allocated_amount) filter (
    where cpa.allocation_status='ACTIVE'
  ),0))::numeric(20,4) as unallocated_amount,
  cp.payment_status
from sales.customer_payments cp
left join sales.customer_payment_allocations cpa
  on cpa.customer_payment_id=cp.customer_payment_id
group by cp.customer_payment_id;

alter table sales.customer_payments enable row level security;
alter table sales.customer_payment_allocations enable row level security;
alter table sales.customer_payment_requests enable row level security;
alter table sales.customer_payment_events enable row level security;

revoke all on sales.customer_payments,sales.customer_payment_allocations,
  sales.customer_payment_requests,sales.customer_payment_events from anon,authenticated;
revoke all on sales.customer_invoice_balances,sales.customer_payment_balances from anon,authenticated;

create or replace function sales.record_customer_payment(
  p_receipt_number varchar,
  p_idempotency_key uuid,
  p_organisation_id uuid,
  p_currency_code varchar,
  p_payment_amount numeric,
  p_payment_method varchar,
  p_payment_reference varchar,
  p_payment_date date,
  p_actor_id uuid,
  p_notes text default null
) returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_existing sales.customer_payment_requests%rowtype;
  v_payment_id uuid;
begin
  if nullif(btrim(p_receipt_number),'') is null
     or p_idempotency_key is null or p_organisation_id is null
     or nullif(btrim(p_currency_code),'') is null
     or p_payment_amount is null or p_payment_amount <= 0
     or p_payment_method not in ('CASH','BANK_TRANSFER','MOBILE_MONEY','CARD','CHEQUE','OTHER')
     or p_payment_date is null or p_actor_id is null then
    raise exception 'Valid receipt, customer, currency, positive amount, method, date, actor and idempotency key are required';
  end if;

  select * into v_existing from sales.customer_payment_requests
  where idempotency_key=p_idempotency_key;
  if found then
    if not exists (
      select 1 from sales.customer_payments cp
      where cp.customer_payment_id=v_existing.customer_payment_id
        and cp.receipt_number=p_receipt_number
        and cp.organisation_id=p_organisation_id
        and cp.currency_code=p_currency_code
        and cp.payment_amount=p_payment_amount
        and cp.payment_method=p_payment_method
        and cp.payment_reference is not distinct from p_payment_reference
        and cp.payment_date=p_payment_date
    ) then
      raise exception 'Idempotency key was already used for a different payment request';
    end if;
    return v_existing.customer_payment_id;
  end if;

  if not exists(select 1 from identity.profiles where user_id=p_actor_id) then
    raise exception 'Payment actor is not a valid user profile';
  end if;
  if not exists(select 1 from org.organisations where organisation_id=p_organisation_id) then
    raise exception 'Customer organisation does not exist';
  end if;

  insert into sales.customer_payments(
    receipt_number,organisation_id,currency_code,payment_amount,
    payment_method,payment_reference,payment_date,received_by,notes
  ) values (
    p_receipt_number,p_organisation_id,upper(p_currency_code),p_payment_amount,
    p_payment_method,p_payment_reference,p_payment_date,p_actor_id,p_notes
  ) returning customer_payment_id into v_payment_id;

  insert into sales.customer_payment_requests(idempotency_key,customer_payment_id,requested_by)
  values(p_idempotency_key,v_payment_id,p_actor_id);

  insert into sales.customer_payment_events(
    customer_payment_id,event_type,actor_id,event_data
  ) values (
    v_payment_id,'PAYMENT_RECEIVED',p_actor_id,
    jsonb_build_object('amount',p_payment_amount,'currency',upper(p_currency_code),
      'method',p_payment_method,'reference',p_payment_reference)
  );
  return v_payment_id;
end;
$function$;

create or replace function sales.allocate_customer_payment(
  p_customer_payment_id uuid,
  p_customer_invoice_id uuid,
  p_amount numeric,
  p_actor_id uuid
) returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_payment sales.customer_payments%rowtype;
  v_invoice sales.customer_invoices%rowtype;
  v_allocated numeric(20,4);
  v_paid numeric(20,4);
  v_allocation_id uuid;
begin
  if p_customer_payment_id is null or p_customer_invoice_id is null
     or p_amount is null or p_amount <= 0 or p_actor_id is null then
    raise exception 'Payment, invoice, positive allocation amount and actor are required';
  end if;
  if not exists(select 1 from identity.profiles where user_id=p_actor_id) then
    raise exception 'Allocation actor is not a valid user profile';
  end if;

  select * into v_payment from sales.customer_payments
  where customer_payment_id=p_customer_payment_id for update;
  if not found or v_payment.payment_status <> 'RECEIVED' then
    raise exception 'Payment does not exist or is not available for allocation';
  end if;

  select * into v_invoice from sales.customer_invoices
  where customer_invoice_id=p_customer_invoice_id for update;
  if not found or v_invoice.invoice_status <> 'ISSUED' then
    raise exception 'Invoice does not exist or is not open for allocation';
  end if;
  if v_payment.organisation_id <> v_invoice.organisation_id
     or v_payment.currency_code <> v_invoice.currency_code then
    raise exception 'Payment and invoice customer/currency must match';
  end if;

  select coalesce(sum(allocated_amount),0) into v_allocated
  from sales.customer_payment_allocations
  where customer_payment_id=p_customer_payment_id and allocation_status='ACTIVE';
  if v_allocated + p_amount > v_payment.payment_amount then
    raise exception 'Allocation exceeds the unallocated payment balance';
  end if;

  select coalesce(sum(cpa.allocated_amount),0) into v_paid
  from sales.customer_payment_allocations cpa
  join sales.customer_payments cp on cp.customer_payment_id=cpa.customer_payment_id
  where cpa.customer_invoice_id=p_customer_invoice_id
    and cpa.allocation_status='ACTIVE' and cp.payment_status='RECEIVED';
  if v_paid + p_amount > v_invoice.grand_total then
    raise exception 'Allocation exceeds the invoice outstanding balance';
  end if;

  insert into sales.customer_payment_allocations(
    customer_payment_id,customer_invoice_id,allocated_amount,allocated_by
  ) values(p_customer_payment_id,p_customer_invoice_id,p_amount,p_actor_id)
  returning customer_payment_allocation_id into v_allocation_id;

  insert into sales.customer_payment_events(
    customer_payment_id,customer_payment_allocation_id,event_type,actor_id,event_data
  ) values(
    p_customer_payment_id,v_allocation_id,'PAYMENT_ALLOCATED',p_actor_id,
    jsonb_build_object('invoice_id',p_customer_invoice_id,'amount',p_amount)
  );
  return v_allocation_id;
end;
$function$;

create or replace function sales.reverse_customer_payment_allocation(
  p_allocation_id uuid,
  p_actor_id uuid,
  p_reason text
) returns void
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_allocation sales.customer_payment_allocations%rowtype;
begin
  if p_allocation_id is null or p_actor_id is null or nullif(btrim(p_reason),'') is null then
    raise exception 'Allocation, actor and reversal reason are required';
  end if;
  if not exists(select 1 from identity.profiles where user_id=p_actor_id) then
    raise exception 'Reversal actor is not a valid user profile';
  end if;

  select * into v_allocation from sales.customer_payment_allocations
  where customer_payment_allocation_id=p_allocation_id for update;
  if not found or v_allocation.allocation_status <> 'ACTIVE' then
    raise exception 'Allocation does not exist or is already reversed';
  end if;

  update sales.customer_payment_allocations
  set allocation_status='REVERSED',reversed_by=p_actor_id,
      reversed_at=now(),reversal_reason=p_reason
  where customer_payment_allocation_id=p_allocation_id;

  insert into sales.customer_payment_events(
    customer_payment_id,customer_payment_allocation_id,event_type,actor_id,reason,event_data
  ) values(
    v_allocation.customer_payment_id,p_allocation_id,'ALLOCATION_REVERSED',
    p_actor_id,p_reason,jsonb_build_object('invoice_id',v_allocation.customer_invoice_id,
      'amount',v_allocation.allocated_amount)
  );
end;
$function$;

create or replace function sales.void_customer_payment(
  p_customer_payment_id uuid,
  p_actor_id uuid,
  p_reason text
) returns void
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_payment sales.customer_payments%rowtype;
  v_allocated numeric(20,4);
begin
  if p_customer_payment_id is null or p_actor_id is null or nullif(btrim(p_reason),'') is null then
    raise exception 'Payment, actor and void reason are required';
  end if;
  if not exists(select 1 from identity.profiles where user_id=p_actor_id) then
    raise exception 'Void actor is not a valid user profile';
  end if;

  select * into v_payment from sales.customer_payments
  where customer_payment_id=p_customer_payment_id for update;
  if not found or v_payment.payment_status <> 'RECEIVED' then
    raise exception 'Payment does not exist or is already void';
  end if;

  select coalesce(sum(allocated_amount),0) into v_allocated
  from sales.customer_payment_allocations
  where customer_payment_id=p_customer_payment_id and allocation_status='ACTIVE';
  if v_allocated > 0 then
    raise exception 'Reverse all active invoice allocations before voiding this payment';
  end if;

  update sales.customer_payments
  set payment_status='VOID',voided_at=now(),voided_by=p_actor_id,void_reason=p_reason
  where customer_payment_id=p_customer_payment_id;

  insert into sales.customer_payment_events(
    customer_payment_id,event_type,actor_id,reason,event_data
  ) values(
    p_customer_payment_id,'PAYMENT_VOIDED',p_actor_id,p_reason,
    jsonb_build_object('amount',v_payment.payment_amount,'currency',v_payment.currency_code)
  );
end;
$function$;

revoke all on function sales.record_customer_payment(varchar,uuid,uuid,varchar,numeric,varchar,varchar,date,uuid,text)
  from public,anon,authenticated;
revoke all on function sales.allocate_customer_payment(uuid,uuid,numeric,uuid)
  from public,anon,authenticated;
revoke all on function sales.reverse_customer_payment_allocation(uuid,uuid,text)
  from public,anon,authenticated;
revoke all on function sales.void_customer_payment(uuid,uuid,text)
  from public,anon,authenticated;

grant select,insert,update,delete on sales.customer_payments,
  sales.customer_payment_allocations,sales.customer_payment_requests,
  sales.customer_payment_events to service_role;
grant select on sales.customer_invoice_balances,sales.customer_payment_balances to service_role;
grant execute on function sales.record_customer_payment(varchar,uuid,uuid,varchar,numeric,varchar,varchar,date,uuid,text)
  to service_role;
grant execute on function sales.allocate_customer_payment(uuid,uuid,numeric,uuid)
  to service_role;
grant execute on function sales.reverse_customer_payment_allocation(uuid,uuid,text)
  to service_role;
grant execute on function sales.void_customer_payment(uuid,uuid,text)
  to service_role;

commit;
