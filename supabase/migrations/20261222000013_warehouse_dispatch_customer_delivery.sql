
begin;

create table logistics.dispatches (
  dispatch_id uuid primary key default gen_random_uuid(),
  dispatch_number varchar(40) not null unique,
  sales_order_id uuid not null references sales.sales_orders(sales_order_id) on delete restrict,
  warehouse_id uuid not null references logistics.warehouses(warehouse_id) on delete restrict,
  dispatch_status varchar(24) not null default 'DRAFT'
    check (dispatch_status in ('DRAFT','READY','DISPATCHED','CANCELLED')),
  carrier_name varchar(160),
  driver_name varchar(160),
  driver_phone varchar(40),
  vehicle_registration varchar(40),
  tracking_reference varchar(120),
  planned_dispatch_at timestamptz,
  dispatched_at timestamptz,
  created_by uuid not null references identity.profiles(user_id) on delete restrict,
  created_at timestamptz not null default now(),
  check ((dispatch_status <> 'DISPATCHED') or dispatched_at is not null)
);

create index dispatches_order_idx on logistics.dispatches(sales_order_id, created_at);
create index dispatches_warehouse_status_idx on logistics.dispatches(warehouse_id, dispatch_status, planned_dispatch_at);

create table logistics.dispatch_lines (
  dispatch_line_id uuid primary key default gen_random_uuid(),
  dispatch_id uuid not null references logistics.dispatches(dispatch_id) on delete restrict,
  line_number integer not null check (line_number > 0),
  sales_order_line_id uuid not null references sales.sales_order_lines(sales_order_line_id) on delete restrict,
  stock_reservation_allocation_id uuid not null references inventory.stock_reservation_allocations(stock_reservation_allocation_id) on delete restrict,
  dispatch_quantity numeric(20,6) not null check (dispatch_quantity > 0),
  inventory_movement_line_id uuid references inventory.inventory_movement_lines(inventory_movement_line_id) on delete restrict,
  created_at timestamptz not null default now(),
  unique(dispatch_id, line_number)
);

create index dispatch_lines_order_line_idx on logistics.dispatch_lines(sales_order_line_id);
create index dispatch_lines_reservation_allocation_idx on logistics.dispatch_lines(stock_reservation_allocation_id);

create table logistics.dispatch_events (
  dispatch_event_id uuid primary key default gen_random_uuid(),
  dispatch_id uuid not null references logistics.dispatches(dispatch_id) on delete restrict,
  event_type varchar(40) not null,
  event_at timestamptz not null default now(),
  actor_id uuid not null references identity.profiles(user_id) on delete restrict,
  reason text,
  event_data jsonb not null default '{}'::jsonb
);

create index dispatch_events_dispatch_time_idx on logistics.dispatch_events(dispatch_id, event_at);

create table logistics.delivery_records (
  delivery_record_id uuid primary key default gen_random_uuid(),
  delivery_number varchar(40) not null unique,
  dispatch_id uuid not null references logistics.dispatches(dispatch_id) on delete restrict,
  delivery_status varchar(24) not null default 'PENDING'
    check (delivery_status in ('PENDING','PARTIALLY_DELIVERED','DELIVERED','FAILED')),
  attempted_at timestamptz,
  delivered_at timestamptz,
  received_by_name varchar(160),
  receiver_role varchar(120),
  proof_reference text,
  notes text,
  recorded_by uuid not null references identity.profiles(user_id) on delete restrict,
  created_at timestamptz not null default now(),
  check ((delivery_status <> 'DELIVERED') or delivered_at is not null)
);

create index delivery_records_dispatch_idx on logistics.delivery_records(dispatch_id, created_at);

create table logistics.delivery_line_results (
  delivery_line_result_id uuid primary key default gen_random_uuid(),
  delivery_record_id uuid not null references logistics.delivery_records(delivery_record_id) on delete restrict,
  dispatch_line_id uuid not null references logistics.dispatch_lines(dispatch_line_id) on delete restrict,
  accepted_quantity numeric(20,6) not null default 0 check (accepted_quantity >= 0),
  rejected_quantity numeric(20,6) not null default 0 check (rejected_quantity >= 0),
  disputed_quantity numeric(20,6) not null default 0 check (disputed_quantity >= 0),
  rejection_reason text,
  dispute_reason text,
  created_at timestamptz not null default now(),
  check (accepted_quantity + rejected_quantity + disputed_quantity > 0),
  unique(delivery_record_id, dispatch_line_id),
  check ((rejected_quantity = 0) or nullif(btrim(rejection_reason), '') is not null),
  check ((disputed_quantity = 0) or nullif(btrim(dispute_reason), '') is not null)
);

create index delivery_line_results_dispatch_line_idx on logistics.delivery_line_results(dispatch_line_id);

create table logistics.dispatch_posting_requests (
  dispatch_posting_request_id uuid primary key default gen_random_uuid(),
  idempotency_key uuid not null unique,
  dispatch_id uuid not null unique references logistics.dispatches(dispatch_id) on delete restrict,
  inventory_movement_id uuid not null unique references inventory.inventory_movements(inventory_movement_id) on delete restrict,
  requested_by uuid not null references identity.profiles(user_id) on delete restrict,
  requested_at timestamptz not null default now()
);

alter table logistics.dispatches enable row level security;
alter table logistics.dispatch_lines enable row level security;
alter table logistics.dispatch_events enable row level security;
alter table logistics.delivery_records enable row level security;
alter table logistics.delivery_line_results enable row level security;
alter table logistics.dispatch_posting_requests enable row level security;

revoke all on logistics.dispatches, logistics.dispatch_lines, logistics.dispatch_events,
  logistics.delivery_records, logistics.delivery_line_results, logistics.dispatch_posting_requests
  from anon, authenticated;

create or replace function logistics.post_warehouse_dispatch(
  p_dispatch_id uuid,
  p_idempotency_key uuid,
  p_actor_id uuid
) returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_dispatch logistics.dispatches%rowtype;
  v_existing logistics.dispatch_posting_requests%rowtype;
  v_movement_id uuid;
  v_line record;
  v_scope inventory.stock_scopes%rowtype;
  v_allocation inventory.stock_reservation_allocations%rowtype;
  v_new_qty numeric(20,6);
  v_new_value numeric(20,4);
  v_unit_cost numeric(20,4);
  v_movement_line_id uuid;
  v_line_no integer := 0;
begin
  if p_dispatch_id is null or p_idempotency_key is null or p_actor_id is null then
    raise exception 'Dispatch, idempotency key and actor are required';
  end if;

  select * into v_existing
  from logistics.dispatch_posting_requests
  where idempotency_key = p_idempotency_key;

  if found then
    if v_existing.dispatch_id <> p_dispatch_id then
      raise exception 'Idempotency key already belongs to another dispatch';
    end if;
    return v_existing.inventory_movement_id;
  end if;

  select * into v_dispatch
  from logistics.dispatches
  where dispatch_id = p_dispatch_id
  for update;

  if not found or v_dispatch.dispatch_status <> 'READY' then
    raise exception 'Dispatch must exist and be READY before posting';
  end if;

  if not exists (
    select 1 from logistics.dispatch_lines
    where dispatch_id = p_dispatch_id
  ) then
    raise exception 'Dispatch has no lines';
  end if;

  if exists (
    select 1
    from logistics.dispatch_lines dl
    join inventory.stock_reservation_allocations ra
      on ra.stock_reservation_allocation_id = dl.stock_reservation_allocation_id
    join inventory.stock_reservations sr
      on sr.stock_reservation_id = ra.stock_reservation_id
    join sales.sales_order_lines sol
      on sol.sales_order_line_id = dl.sales_order_line_id
    where dl.dispatch_id = p_dispatch_id
      and (
        sr.sales_order_id <> v_dispatch.sales_order_id
        or sr.warehouse_id <> v_dispatch.warehouse_id
        or ra.sales_order_line_id <> dl.sales_order_line_id
        or sol.sales_order_id <> v_dispatch.sales_order_id
      )
  ) then
    raise exception 'Dispatch lines must match the dispatch order, warehouse and reservation allocation';
  end if;

  v_movement_id := gen_random_uuid();

  insert into inventory.inventory_movements (
    inventory_movement_id, movement_number, movement_type, movement_status,
    movement_at, warehouse_id, reference_note, reason, created_by
  ) values (
    v_movement_id,
    'MOV-DSP-' || upper(substr(replace(v_movement_id::text, '-', ''), 1, 16)),
    'ISSUE', 'APPROVED', now(), v_dispatch.warehouse_id,
    v_dispatch.dispatch_number, 'Warehouse dispatch consumption', p_actor_id
  );

  for v_line in
    select dl.*, ra.stock_scope_id, ra.inventory_lot_id, ra.storage_location_id
    from logistics.dispatch_lines dl
    join inventory.stock_reservation_allocations ra
      on ra.stock_reservation_allocation_id = dl.stock_reservation_allocation_id
    where dl.dispatch_id = p_dispatch_id
    order by dl.line_number
    for update of dl, ra
  loop
    select * into v_allocation
    from inventory.stock_reservation_allocations
    where stock_reservation_allocation_id = v_line.stock_reservation_allocation_id
    for update;

    if v_line.dispatch_quantity >
      (v_allocation.allocated_quantity - v_allocation.consumed_quantity - v_allocation.released_quantity) then
      raise exception 'Dispatch quantity exceeds remaining reserved allocation';
    end if;

    select * into v_scope
    from inventory.stock_scopes
    where stock_scope_id = v_line.stock_scope_id
    for update;

    if not found or v_scope.warehouse_id <> v_dispatch.warehouse_id then
      raise exception 'Reservation stock scope does not belong to dispatch warehouse';
    end if;

    v_unit_cost := v_scope.moving_average_unit_cost;
    v_new_qty := v_scope.on_hand_quantity - v_line.dispatch_quantity;
    if v_new_qty < 0 or v_scope.reserved_quantity < v_line.dispatch_quantity then
      raise exception 'Stock scope cannot cover reserved dispatch quantity';
    end if;

    v_new_value := greatest(0, v_scope.inventory_value - round(v_line.dispatch_quantity * v_unit_cost, 4));

    update inventory.lot_balances
    set on_hand_quantity = on_hand_quantity - v_line.dispatch_quantity,
        reserved_quantity = reserved_quantity - v_line.dispatch_quantity,
        updated_at = now()
    where inventory_lot_id = v_line.inventory_lot_id
      and storage_location_id = v_line.storage_location_id
      and on_hand_quantity >= v_line.dispatch_quantity
      and reserved_quantity >= v_line.dispatch_quantity;

    if not found then
      raise exception 'Lot balance cannot cover reserved dispatch quantity';
    end if;

    update inventory.stock_scopes
    set on_hand_quantity = v_new_qty,
        reserved_quantity = reserved_quantity - v_line.dispatch_quantity,
        inventory_value = v_new_value,
        moving_average_unit_cost = case when v_new_qty = 0 then 0 else round(v_new_value / v_new_qty, 4) end,
        last_movement_at = now(),
        updated_at = now()
    where stock_scope_id = v_scope.stock_scope_id;

    v_line_no := v_line_no + 1;
    insert into inventory.inventory_movement_lines (
      inventory_movement_id, line_number, stock_scope_id, inventory_lot_id,
      from_storage_location_id, quantity, unit_cost, extended_value, reason
    ) values (
      v_movement_id, v_line_no, v_line.stock_scope_id, v_line.inventory_lot_id,
      v_line.storage_location_id, v_line.dispatch_quantity, v_unit_cost,
      round(v_line.dispatch_quantity * v_unit_cost, 4), 'Dispatch ' || v_dispatch.dispatch_number
    ) returning inventory_movement_line_id into v_movement_line_id;

    update logistics.dispatch_lines
    set inventory_movement_line_id = v_movement_line_id
    where dispatch_line_id = v_line.dispatch_line_id;

    update inventory.stock_reservation_allocations
    set consumed_quantity = consumed_quantity + v_line.dispatch_quantity,
        allocation_status = case
          when consumed_quantity + v_line.dispatch_quantity + released_quantity = allocated_quantity then 'CONSUMED'
          else 'PARTIALLY_CONSUMED'
        end
    where stock_reservation_allocation_id = v_line.stock_reservation_allocation_id;
  end loop;

  update inventory.inventory_movements
  set movement_status = 'POSTED', posted_by = p_actor_id, posted_at = now()
  where inventory_movement_id = v_movement_id;

  insert into inventory.inventory_posting_requests (
    idempotency_key, inventory_movement_id, requested_by, result_status, completed_at
  ) values (
    p_idempotency_key, v_movement_id, p_actor_id, 'SUCCEEDED', now()
  );

  insert into logistics.dispatch_posting_requests (
    idempotency_key, dispatch_id, inventory_movement_id, requested_by
  ) values (
    p_idempotency_key, p_dispatch_id, v_movement_id, p_actor_id
  );

  update logistics.dispatches
  set dispatch_status = 'DISPATCHED', dispatched_at = now()
  where dispatch_id = p_dispatch_id;

  insert into logistics.dispatch_events (
    dispatch_id, event_type, actor_id, reason, event_data
  ) values (
    p_dispatch_id, 'DISPATCH_POSTED', p_actor_id,
    'Reserved stock consumed through posted inventory movement',
    jsonb_build_object('inventory_movement_id', v_movement_id, 'idempotency_key', p_idempotency_key)
  );

  return v_movement_id;
end;
$function$;

revoke all on function logistics.post_warehouse_dispatch(uuid, uuid, uuid) from public, anon, authenticated;


grant select, insert, update, delete on logistics.dispatches,
  logistics.dispatch_lines, logistics.dispatch_events, logistics.delivery_records,
  logistics.delivery_line_results, logistics.dispatch_posting_requests
to service_role;
grant execute on function logistics.post_warehouse_dispatch(uuid, uuid, uuid) to service_role;

commit;
