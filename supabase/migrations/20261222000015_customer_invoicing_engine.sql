
begin;

create table sales.customer_invoices (
  customer_invoice_id uuid primary key default gen_random_uuid(),
  invoice_number varchar(50) not null unique,
  sales_order_id uuid not null references sales.sales_orders(sales_order_id) on delete restrict,
  organisation_id uuid not null references org.organisations(organisation_id) on delete restrict,
  currency_code varchar(3) not null,
  invoice_status varchar(20) not null default 'ISSUED'
    check (invoice_status in ('ISSUED','VOID')),
  invoice_date date not null default current_date,
  due_date date,
  subtotal numeric(20,4) not null default 0 check (subtotal >= 0),
  discount_total numeric(20,4) not null default 0 check (discount_total >= 0),
  tax_total numeric(20,4) not null default 0 check (tax_total >= 0),
  grand_total numeric(20,4) not null default 0 check (grand_total >= 0),
  created_by uuid not null references identity.profiles(user_id) on delete restrict,
  created_at timestamptz not null default now(),
  issued_at timestamptz not null default now(),
  voided_at timestamptz,
  voided_by uuid references identity.profiles(user_id) on delete restrict,
  void_reason text,
  check ((invoice_status <> 'VOID') or (voided_at is not null and voided_by is not null and nullif(btrim(void_reason),'') is not null))
);

create index customer_invoices_order_idx on sales.customer_invoices(sales_order_id, invoice_date);
create index customer_invoices_customer_idx on sales.customer_invoices(organisation_id, invoice_date, invoice_status);

create table sales.customer_invoice_lines (
  customer_invoice_line_id uuid primary key default gen_random_uuid(),
  customer_invoice_id uuid not null references sales.customer_invoices(customer_invoice_id) on delete restrict,
  sales_order_line_id uuid not null references sales.sales_order_lines(sales_order_line_id) on delete restrict,
  line_number integer not null check (line_number > 0),
  description_snapshot text not null,
  unit_id uuid not null,
  invoiced_quantity numeric(20,6) not null check (invoiced_quantity > 0),
  unit_price numeric(20,4) not null check (unit_price >= 0),
  subtotal numeric(20,4) not null check (subtotal >= 0),
  discount_amount numeric(20,4) not null default 0 check (discount_amount >= 0),
  tax_amount numeric(20,4) not null default 0 check (tax_amount >= 0),
  line_total numeric(20,4) not null check (line_total >= 0),
  created_at timestamptz not null default now(),
  unique(customer_invoice_id, line_number)
);

create index customer_invoice_lines_order_line_idx
  on sales.customer_invoice_lines(sales_order_line_id);

create table sales.customer_invoice_line_deliveries (
  customer_invoice_line_delivery_id uuid primary key default gen_random_uuid(),
  customer_invoice_line_id uuid not null references sales.customer_invoice_lines(customer_invoice_line_id) on delete restrict,
  delivery_line_result_id uuid not null references logistics.delivery_line_results(delivery_line_result_id) on delete restrict,
  invoiced_quantity numeric(20,6) not null check (invoiced_quantity > 0),
  created_at timestamptz not null default now(),
  unique(customer_invoice_line_id, delivery_line_result_id)
);

create index customer_invoice_delivery_result_idx
  on sales.customer_invoice_line_deliveries(delivery_line_result_id);

create table sales.customer_invoice_requests (
  customer_invoice_request_id uuid primary key default gen_random_uuid(),
  idempotency_key uuid not null unique,
  customer_invoice_id uuid not null unique references sales.customer_invoices(customer_invoice_id) on delete restrict,
  requested_by uuid not null references identity.profiles(user_id) on delete restrict,
  requested_at timestamptz not null default now()
);

create table sales.customer_invoice_events (
  customer_invoice_event_id uuid primary key default gen_random_uuid(),
  customer_invoice_id uuid not null references sales.customer_invoices(customer_invoice_id) on delete restrict,
  event_type varchar(40) not null,
  event_at timestamptz not null default now(),
  actor_id uuid not null references identity.profiles(user_id) on delete restrict,
  reason text,
  event_data jsonb not null default '{}'::jsonb
);

create index customer_invoice_events_invoice_idx
  on sales.customer_invoice_events(customer_invoice_id, event_at);

alter table sales.customer_invoices enable row level security;
alter table sales.customer_invoice_lines enable row level security;
alter table sales.customer_invoice_line_deliveries enable row level security;
alter table sales.customer_invoice_requests enable row level security;
alter table sales.customer_invoice_events enable row level security;

revoke all on sales.customer_invoices, sales.customer_invoice_lines,
  sales.customer_invoice_line_deliveries, sales.customer_invoice_requests,
  sales.customer_invoice_events from anon, authenticated;

create or replace function sales.create_customer_invoice_from_accepted_deliveries(
  p_invoice_number varchar,
  p_idempotency_key uuid,
  p_delivery_line_result_ids uuid[],
  p_actor_id uuid,
  p_due_date date default null,
  p_invoice_date date default current_date
) returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_existing sales.customer_invoice_requests%rowtype;
  v_first logistics.delivery_line_results%rowtype;
  v_result logistics.delivery_line_results%rowtype;
  v_dispatch_line logistics.dispatch_lines%rowtype;
  v_delivery logistics.delivery_records%rowtype;
  v_dispatch logistics.dispatches%rowtype;
  v_order sales.sales_orders%rowtype;
  v_order_line sales.sales_order_lines%rowtype;
  v_invoice_id uuid;
  v_invoice_line_id uuid;
  v_result_id uuid;
  v_qty numeric(20,6);
  v_already_invoiced numeric(20,6);
  v_subtotal numeric(20,4);
  v_discount numeric(20,4);
  v_tax numeric(20,4);
  v_total numeric(20,4);
  v_line_no integer := 0;
  v_header_subtotal numeric(20,4) := 0;
  v_header_discount numeric(20,4) := 0;
  v_header_tax numeric(20,4) := 0;
  v_header_total numeric(20,4) := 0;
  v_order_id uuid;
  v_customer_id uuid;
  v_currency varchar(3);
begin
  if p_invoice_number is null or nullif(btrim(p_invoice_number),'') is null
     or p_idempotency_key is null or p_actor_id is null
     or p_delivery_line_result_ids is null
     or cardinality(p_delivery_line_result_ids) = 0
     or p_invoice_date is null then
    raise exception 'Invoice number, idempotency key, actor, invoice date and accepted delivery results are required';
  end if;

  if cardinality(p_delivery_line_result_ids) <>
     (select count(distinct x) from unnest(p_delivery_line_result_ids) x) then
    raise exception 'Duplicate delivery result IDs are not allowed';
  end if;

  select * into v_existing
  from sales.customer_invoice_requests
  where idempotency_key = p_idempotency_key;

  if found then
    if not exists (
      select 1 from sales.customer_invoices ci
      where ci.customer_invoice_id=v_existing.customer_invoice_id
        and ci.invoice_number=p_invoice_number
    ) or (
      select count(*) from sales.customer_invoice_line_deliveries cild
      join sales.customer_invoice_lines cil on cil.customer_invoice_line_id=cild.customer_invoice_line_id
      where cil.customer_invoice_id=v_existing.customer_invoice_id
    ) <> cardinality(p_delivery_line_result_ids)
    or exists (
      select 1 from unnest(p_delivery_line_result_ids) x
      where not exists (
        select 1
        from sales.customer_invoice_line_deliveries cild
        join sales.customer_invoice_lines cil on cil.customer_invoice_line_id=cild.customer_invoice_line_id
        where cil.customer_invoice_id=v_existing.customer_invoice_id
          and cild.delivery_line_result_id=x
      )
    ) then
      raise exception 'Idempotency key was already used for a different invoice request';
    end if;
    return v_existing.customer_invoice_id;
  end if;

  if not exists (select 1 from identity.profiles where user_id=p_actor_id) then
    raise exception 'Invoice actor is not a valid user profile';
  end if;

  select dlr.* into v_first
  from logistics.delivery_line_results dlr
  where dlr.delivery_line_result_id = p_delivery_line_result_ids[1]
  for update;

  if not found or v_first.accepted_quantity <= 0 then
    raise exception 'First delivery result is missing or has no accepted quantity';
  end if;

  select d.* into v_delivery
  from logistics.delivery_records d
  where d.delivery_record_id = v_first.delivery_record_id;

  select dp.* into v_dispatch
  from logistics.dispatches dp
  join logistics.dispatch_lines dl on dl.dispatch_id=dp.dispatch_id
  where dl.dispatch_line_id=v_first.dispatch_line_id;

  select so.* into v_order
  from sales.sales_orders so
  where so.sales_order_id=v_dispatch.sales_order_id
  for update;

  v_order_id := v_order.sales_order_id;
  v_customer_id := v_order.organisation_id;
  v_currency := v_order.currency_code;

  if v_order_id is null then
    raise exception 'Could not resolve sales order for accepted delivery';
  end if;

  perform 1
  from logistics.delivery_line_results dlr
  join logistics.dispatch_lines dl on dl.dispatch_line_id=dlr.dispatch_line_id
  join logistics.dispatches dp on dp.dispatch_id=dl.dispatch_id
  where dlr.delivery_line_result_id = any(p_delivery_line_result_ids)
  order by dlr.delivery_line_result_id
  for update of dlr;

  if (select count(*) from logistics.delivery_line_results
      where delivery_line_result_id = any(p_delivery_line_result_ids))
     <> cardinality(p_delivery_line_result_ids) then
    raise exception 'One or more delivery result IDs do not exist';
  end if;

  if exists (
    select 1
    from logistics.delivery_line_results dlr
    join logistics.dispatch_lines dl on dl.dispatch_line_id=dlr.dispatch_line_id
    join logistics.dispatches dp on dp.dispatch_id=dl.dispatch_id
    join logistics.delivery_records dr on dr.delivery_record_id=dlr.delivery_record_id
    where dlr.delivery_line_result_id = any(p_delivery_line_result_ids)
      and (
        dlr.accepted_quantity <= 0
        or dp.sales_order_id <> v_order_id
        or dr.delivery_status not in ('DELIVERED','PARTIALLY_DELIVERED')
      )
  ) then
    raise exception 'All selected results must be accepted quantities from confirmed deliveries on the same sales order';
  end if;

  select coalesce(sum(dlr.accepted_quantity),0)
  into v_qty
  from logistics.delivery_line_results dlr
  where dlr.delivery_line_result_id = any(p_delivery_line_result_ids);

  if v_qty <= 0 then
    raise exception 'No accepted quantity is eligible for invoicing';
  end if;

  insert into sales.customer_invoices (
    invoice_number, sales_order_id, organisation_id, currency_code,
    invoice_status, invoice_date, due_date, created_by
  ) values (
    p_invoice_number, v_order_id, v_customer_id, v_currency,
    'ISSUED', p_invoice_date, p_due_date, p_actor_id
  ) returning customer_invoice_id into v_invoice_id;

  for v_result_id in
    select unnest(p_delivery_line_result_ids)
  loop
    select * into v_result
    from logistics.delivery_line_results
    where delivery_line_result_id=v_result_id;

    select dl.* into v_dispatch_line
    from logistics.delivery_line_results dlr
    join logistics.dispatch_lines dl on dl.dispatch_line_id=dlr.dispatch_line_id
    where dlr.delivery_line_result_id=v_result_id;

    select * into v_order_line
    from sales.sales_order_lines
    where sales_order_line_id=v_dispatch_line.sales_order_line_id
    for update;

    select coalesce(sum(cild.invoiced_quantity),0)
    into v_already_invoiced
    from sales.customer_invoice_line_deliveries cild
    where cild.delivery_line_result_id=v_result_id;

    v_qty := v_result.accepted_quantity - v_already_invoiced;
    if v_qty <= 0 then
      raise exception 'No uninvoiced accepted quantity remains';
    end if;

    if (
      select coalesce(sum(cild.invoiced_quantity),0)
      from sales.customer_invoice_line_deliveries cild
      join sales.customer_invoice_lines cil on cil.customer_invoice_line_id=cild.customer_invoice_line_id
      where cil.sales_order_line_id=v_order_line.sales_order_line_id
    ) + v_qty > v_order_line.ordered_quantity then
      raise exception 'Cumulative invoiced quantity would exceed the sales order line quantity';
    end if;

    v_subtotal := round(v_qty * v_order_line.unit_price, 4);
    v_discount := round(v_order_line.discount_amount * v_qty / v_order_line.ordered_quantity, 4);
    v_tax := round(v_order_line.tax_amount * v_qty / v_order_line.ordered_quantity, 4);
    v_total := greatest(0, v_subtotal - v_discount + v_tax);

    v_line_no := v_line_no + 1;
    insert into sales.customer_invoice_lines (
      customer_invoice_id, sales_order_line_id, line_number, description_snapshot,
      unit_id, invoiced_quantity, unit_price, subtotal, discount_amount, tax_amount, line_total
    ) values (
      v_invoice_id, v_order_line.sales_order_line_id, v_line_no, v_order_line.description_snapshot,
      v_order_line.unit_id, v_qty, v_order_line.unit_price, v_subtotal, v_discount, v_tax, v_total
    ) returning customer_invoice_line_id into v_invoice_line_id;

    insert into sales.customer_invoice_line_deliveries (
      customer_invoice_line_id, delivery_line_result_id, invoiced_quantity
    ) values (
      v_invoice_line_id, v_result_id, v_qty
    );

    v_header_subtotal := v_header_subtotal + v_subtotal;
    v_header_discount := v_header_discount + v_discount;
    v_header_tax := v_header_tax + v_tax;
    v_header_total := v_header_total + v_total;
  end loop;

  update sales.customer_invoices
  set subtotal=v_header_subtotal,
      discount_total=v_header_discount,
      tax_total=v_header_tax,
      grand_total=v_header_total
  where customer_invoice_id=v_invoice_id;

  insert into sales.customer_invoice_requests (
    idempotency_key, customer_invoice_id, requested_by
  ) values (
    p_idempotency_key, v_invoice_id, p_actor_id
  );

  insert into sales.customer_invoice_events (
    customer_invoice_id, event_type, actor_id, reason, event_data
  ) values (
    v_invoice_id, 'INVOICE_ISSUED', p_actor_id,
    'Generated from customer-accepted delivery quantities',
    jsonb_build_object(
      'sales_order_id',v_order_id,
      'delivery_line_result_ids',to_jsonb(p_delivery_line_result_ids),
      'subtotal',v_header_subtotal,
      'discount_total',v_header_discount,
      'tax_total',v_header_tax,
      'grand_total',v_header_total
    )
  );

  return v_invoice_id;
end;
$function$;

revoke all on function sales.create_customer_invoice_from_accepted_deliveries(varchar, uuid, uuid[], uuid, date, date)
  from public, anon, authenticated;

grant select, insert, update, delete on sales.customer_invoices,
  sales.customer_invoice_lines, sales.customer_invoice_line_deliveries,
  sales.customer_invoice_requests, sales.customer_invoice_events
  to service_role;
grant execute on function sales.create_customer_invoice_from_accepted_deliveries(varchar, uuid, uuid[], uuid, date, date)
  to service_role;

commit;
