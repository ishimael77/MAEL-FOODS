-- MAEL FOODS — Migration 0042
-- Customer return inventory valuation and COGS reversal journal draft.
begin;

create table if not exists finance.customer_return_inventory_gl_events (
  customer_return_inventory_gl_event_id uuid primary key default gen_random_uuid(),
  customer_return_inventory_posting_id uuid not null unique
    references sales.customer_return_inventory_postings(customer_return_inventory_posting_id) on delete restrict,
  ledger_book_id uuid not null references finance.ledger_books(ledger_book_id) on delete restrict,
  journal_id uuid not null unique references finance.journal_entries(journal_id) on delete restrict,
  idempotency_key uuid not null unique,
  request_fingerprint text not null,
  actor_id uuid not null references identity.profiles(user_id) on delete restrict,
  created_at timestamptz not null default now()
);

create table if not exists finance.customer_return_inventory_gl_event_history (
  customer_return_inventory_gl_event_history_id uuid primary key default gen_random_uuid(),
  customer_return_inventory_gl_event_id uuid not null
    references finance.customer_return_inventory_gl_events(customer_return_inventory_gl_event_id) on delete restrict,
  event_type varchar(40) not null check (event_type in ('DRAFT_BUILT')),
  event_data jsonb not null default '{}'::jsonb,
  actor_id uuid not null references identity.profiles(user_id) on delete restrict,
  created_at timestamptz not null default now()
);

alter table finance.customer_return_inventory_gl_events enable row level security;
alter table finance.customer_return_inventory_gl_event_history enable row level security;
revoke all on finance.customer_return_inventory_gl_events,finance.customer_return_inventory_gl_event_history
 from public,anon,authenticated;
grant select,insert,update on finance.customer_return_inventory_gl_events to service_role;
grant select,insert on finance.customer_return_inventory_gl_event_history to service_role;

create or replace function finance.build_customer_return_inventory_journal_draft(
  p_ledger_book_id uuid,
  p_customer_return_inventory_posting_id uuid,
  p_journal_number varchar,
  p_journal_date date,
  p_idempotency_key uuid,
  p_actor_id uuid
) returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_posting sales.customer_return_inventory_postings%rowtype;
  v_movement inventory.inventory_movements%rowtype;
  v_line inventory.inventory_movement_lines%rowtype;
  v_warehouse logistics.warehouses%rowtype;
  v_book finance.ledger_books%rowtype;
  v_existing finance.customer_return_inventory_gl_events%rowtype;
  v_fingerprint text;
  v_amount numeric(20,4);
  v_journal_id uuid;
  v_event_id uuid;
begin
  if p_ledger_book_id is null or p_customer_return_inventory_posting_id is null
     or nullif(btrim(p_journal_number),'') is null or p_journal_date is null
     or p_idempotency_key is null or p_actor_id is null then
    raise exception 'Ledger book, return posting, journal number/date, idempotency key and actor are required';
  end if;
  if not exists(select 1 from identity.profiles where user_id=p_actor_id) then
    raise exception 'Valid journal builder actor required';
  end if;

  v_fingerprint:=md5(concat_ws('|',p_ledger_book_id::text,
    p_customer_return_inventory_posting_id::text,p_journal_number,p_journal_date::text));

  -- Replay before checking mutable journal/source state.
  select * into v_existing from finance.customer_return_inventory_gl_events
   where idempotency_key=p_idempotency_key for update;
  if found then
    if v_existing.request_fingerprint<>v_fingerprint then
      raise exception 'Idempotency key reused with different return accounting inputs';
    end if;
    return v_existing.journal_id;
  end if;

  select * into v_posting from sales.customer_return_inventory_postings
   where customer_return_inventory_posting_id=p_customer_return_inventory_posting_id for update;
  if not found then raise exception 'Customer return inventory posting not found'; end if;

  select * into v_movement from inventory.inventory_movements
   where inventory_movement_id=v_posting.inventory_movement_id;
  if not found or v_movement.movement_type<>'RETURN' or v_movement.movement_status<>'POSTED'
     or v_movement.posted_at is null then
    raise exception 'A posted RETURN inventory movement is required before accounting';
  end if;

  select * into v_line from inventory.inventory_movement_lines
   where inventory_movement_id=v_posting.inventory_movement_id
     and inventory_lot_id=v_posting.returned_inventory_lot_id
     and stock_scope_id=v_posting.stock_scope_id;
  if not found or v_line.quantity<>v_posting.accepted_quantity
     or v_line.unit_cost<>v_posting.unit_cost then
    raise exception 'Return movement line does not reconcile to the return intake register';
  end if;

  v_amount:=round(v_line.quantity*v_line.unit_cost,4);
  if v_amount<=0 or v_line.extended_value<>v_amount then
    raise exception 'Return inventory valuation must be positive and reconcile to posted movement value';
  end if;

  select * into v_warehouse from logistics.warehouses
   where warehouse_id=v_posting.return_warehouse_id;
  if not found then raise exception 'Return warehouse not found'; end if;

  select * into v_book from finance.ledger_books
   where ledger_book_id=p_ledger_book_id and book_status='ACTIVE' for update;
  if not found or v_book.organisation_id<>v_warehouse.organisation_id then
    raise exception 'Active ledger book must belong to the return warehouse organisation';
  end if;

  v_journal_id:=finance.build_subledger_journal_draft(
    p_ledger_book_id,
    'INVENTORY_MOVEMENT',
    v_posting.inventory_movement_id,
    'MOVEMENT_POSTED',
    p_journal_number,
    p_journal_date,
    'Customer return inventory valuation and cost of goods sold reversal',
    v_book.functional_currency_code,
    1,
    jsonb_build_array(
      jsonb_build_object(
        'account_role_code','INVENTORY',
        'description','Accepted customer return inventory: '||v_movement.movement_number,
        'debit',v_amount
      ),
      jsonb_build_object(
        'account_role_code','COST_OF_GOODS_SOLD',
        'description','Reverse cost of goods sold for accepted customer return: '||v_movement.movement_number,
        'credit',v_amount
      )
    ),
    p_idempotency_key,
    p_actor_id
  );

  insert into finance.customer_return_inventory_gl_events(
    customer_return_inventory_posting_id,ledger_book_id,journal_id,
    idempotency_key,request_fingerprint,actor_id
  ) values (
    p_customer_return_inventory_posting_id,p_ledger_book_id,v_journal_id,
    p_idempotency_key,v_fingerprint,p_actor_id
  ) returning customer_return_inventory_gl_event_id into v_event_id;

  insert into finance.customer_return_inventory_gl_event_history(
    customer_return_inventory_gl_event_id,event_type,event_data,actor_id
  ) values (
    v_event_id,'DRAFT_BUILT',
    jsonb_build_object('journal_id',v_journal_id,
      'inventory_movement_id',v_posting.inventory_movement_id,
      'returned_inventory_lot_id',v_posting.returned_inventory_lot_id,
      'quantity',v_posting.accepted_quantity,'unit_cost',v_posting.unit_cost,
      'inventory_value',v_amount,
      'debit_role','INVENTORY','credit_role','COST_OF_GOODS_SOLD'),
    p_actor_id
  );

  return v_journal_id;
end;
$function$;

revoke all on function finance.build_customer_return_inventory_journal_draft(uuid,uuid,character varying,date,uuid,uuid)
 from public,anon,authenticated;
grant execute on function finance.build_customer_return_inventory_journal_draft(uuid,uuid,character varying,date,uuid,uuid)
 to service_role;

commit;