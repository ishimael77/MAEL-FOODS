-- MAEL FOODS — Migration 0043
-- Independent QA approval and safe full-lot release for returned inventory.
begin;

create table if not exists sales.customer_return_quality_reviews (
  customer_return_quality_review_id uuid primary key default gen_random_uuid(),
  customer_return_inventory_posting_id uuid not null unique
    references sales.customer_return_inventory_postings(customer_return_inventory_posting_id) on delete restrict,
  returned_inventory_lot_id uuid not null unique
    references inventory.inventory_lots(inventory_lot_id) on delete restrict,
  review_decision varchar(32) not null check (review_decision in ('APPROVED_FOR_RESTOCK')),
  review_notes text not null,
  reviewed_by uuid not null references identity.profiles(user_id) on delete restrict,
  reviewed_at timestamptz not null default now(),
  release_movement_id uuid not null unique
    references inventory.inventory_movements(inventory_movement_id) on delete restrict,
  idempotency_key uuid not null unique,
  request_fingerprint text not null
);

create table if not exists sales.customer_return_quality_review_events (
  customer_return_quality_review_event_id uuid primary key default gen_random_uuid(),
  customer_return_quality_review_id uuid not null
    references sales.customer_return_quality_reviews(customer_return_quality_review_id) on delete restrict,
  event_type varchar(40) not null check (event_type in ('APPROVED_FOR_RESTOCK','QUARANTINE_RELEASED')),
  event_data jsonb not null default '{}'::jsonb,
  actor_id uuid not null references identity.profiles(user_id) on delete restrict,
  occurred_at timestamptz not null default now()
);

alter table sales.customer_return_quality_reviews enable row level security;
alter table sales.customer_return_quality_review_events enable row level security;
revoke all on sales.customer_return_quality_reviews,sales.customer_return_quality_review_events
  from public,anon,authenticated;
grant select,insert on sales.customer_return_quality_reviews to service_role;
grant select,insert on sales.customer_return_quality_review_events to service_role;

-- Defence in depth: a lot cannot become AVAILABLE while any quarantined
-- quantity remains in any of its storage locations.
create or replace function inventory.guard_lot_available_requires_zero_quarantine()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_quarantined numeric(20,6);
begin
  if new.lot_status='AVAILABLE' and old.lot_status is distinct from new.lot_status then
    select coalesce(sum(lb.quarantined_quantity),0)
      into v_quarantined
    from inventory.lot_balances lb
    where lb.inventory_lot_id=new.inventory_lot_id;

    if v_quarantined<>0 then
      raise exception 'A lot cannot become AVAILABLE while quarantined quantity remains';
    end if;
    if new.quality_status not in ('APPROVED','CONDITIONAL') then
      raise exception 'A lot cannot become AVAILABLE without an approved quality status';
    end if;
  end if;
  return new;
end;
$function$;

drop trigger if exists lot_available_quarantine_guard on inventory.inventory_lots;
create trigger lot_available_quarantine_guard
before update of lot_status on inventory.inventory_lots
for each row execute function inventory.guard_lot_available_requires_zero_quarantine();

revoke all on function inventory.guard_lot_available_requires_zero_quarantine()
  from public,anon,authenticated;

create or replace function sales.approve_customer_return_lot_for_restock(
  p_customer_return_inventory_posting_id uuid,
  p_release_movement_number varchar,
  p_idempotency_key uuid,
  p_actor_id uuid,
  p_review_notes text
) returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_posting sales.customer_return_inventory_postings%rowtype;
  v_return_line sales.customer_return_lines%rowtype;
  v_lot inventory.inventory_lots%rowtype;
  v_scope inventory.stock_scopes%rowtype;
  v_balance inventory.lot_balances%rowtype;
  v_existing sales.customer_return_quality_reviews%rowtype;
  v_fingerprint text;
  v_movement_id uuid;
  v_movement_line_id uuid;
  v_review_id uuid;
  v_balance_count integer;
  v_total_on_hand numeric(20,6);
  v_total_quarantined numeric(20,6);
  v_total_reserved numeric(20,6);
begin
  if p_customer_return_inventory_posting_id is null
     or nullif(btrim(p_release_movement_number),'') is null
     or p_idempotency_key is null or p_actor_id is null
     or nullif(btrim(p_review_notes),'') is null then
    raise exception 'Return posting, movement number, idempotency key, actor and QA notes are required';
  end if;
  if not exists(select 1 from identity.profiles where user_id=p_actor_id) then
    raise exception 'Valid quality reviewer is required';
  end if;

  v_fingerprint:=md5(concat_ws('|',p_customer_return_inventory_posting_id::text,
    btrim(p_release_movement_number),btrim(p_review_notes)));

  -- Idempotent replay before checking mutable lot state.
  select * into v_existing
  from sales.customer_return_quality_reviews
  where idempotency_key=p_idempotency_key;
  if found then
    if v_existing.request_fingerprint<>v_fingerprint then
      raise exception 'Idempotency key reused with different quality-release inputs';
    end if;
    return v_existing.release_movement_id;
  end if;

  select * into v_posting
  from sales.customer_return_inventory_postings
  where customer_return_inventory_posting_id=p_customer_return_inventory_posting_id
  for update;
  if not found then raise exception 'Customer return inventory posting not found'; end if;

  select * into v_return_line
  from sales.customer_return_lines
  where customer_return_line_id=v_posting.customer_return_line_id
  for update;
  if not found or v_return_line.inspected_at is null
     or v_return_line.accepted_quantity<>v_posting.accepted_quantity
     or v_return_line.inventory_disposition not in ('QUARANTINE_FOR_REVIEW','RESTOCK_AFTER_QA') then
    raise exception 'Return line is not eligible for independent restock review';
  end if;

  if p_actor_id=v_return_line.inspected_by or p_actor_id=v_posting.posted_by then
    raise exception 'Quality reviewer must be independent of the return inspector and inventory receiver';
  end if;

  select * into v_lot
  from inventory.inventory_lots
  where inventory_lot_id=v_posting.returned_inventory_lot_id
  for update;
  if not found or v_lot.lot_status<>'QUARANTINED'
     or v_lot.quality_status not in ('PENDING','QUARANTINED') then
    raise exception 'Returned lot must still be pending in quarantine';
  end if;

  select * into v_scope
  from inventory.stock_scopes
  where stock_scope_id=v_posting.stock_scope_id
  for update;
  if not found then raise exception 'Return stock scope not found'; end if;

  select count(*),coalesce(sum(on_hand_quantity),0),
         coalesce(sum(quarantined_quantity),0),coalesce(sum(reserved_quantity),0)
    into v_balance_count,v_total_on_hand,v_total_quarantined,v_total_reserved
  from inventory.lot_balances
  where inventory_lot_id=v_posting.returned_inventory_lot_id;

  if v_balance_count<>1
     or v_total_on_hand<>v_posting.accepted_quantity
     or v_total_quarantined<>v_posting.accepted_quantity
     or v_total_reserved<>0
     or v_scope.quarantined_quantity<v_posting.accepted_quantity then
    raise exception 'Safe release requires the complete returned lot to be quarantined in exactly one location with no reservations';
  end if;

  select * into v_balance
  from inventory.lot_balances
  where inventory_lot_id=v_posting.returned_inventory_lot_id
  for update;

  v_movement_id:=gen_random_uuid();
  v_movement_line_id:=gen_random_uuid();

  insert into inventory.inventory_movements(
    inventory_movement_id,movement_number,movement_type,movement_status,
    movement_at,warehouse_id,reference_note,reason,created_by
  ) values (
    v_movement_id,btrim(p_release_movement_number),'RELEASE_QUARANTINE','APPROVED',
    now(),v_posting.return_warehouse_id,
    (select cr.return_number from sales.customer_returns cr
      join sales.customer_return_lines rl on rl.customer_return_id=cr.customer_return_id
      where rl.customer_return_line_id=v_posting.customer_return_line_id),
    'Independent QA approved full returned lot for restock',p_actor_id
  );

  insert into inventory.inventory_movement_lines(
    inventory_movement_line_id,inventory_movement_id,line_number,
    stock_scope_id,inventory_lot_id,to_storage_location_id,
    quantity,unit_cost,reason
  ) values (
    v_movement_line_id,v_movement_id,1,v_posting.stock_scope_id,
    v_posting.returned_inventory_lot_id,v_balance.storage_location_id,
    v_posting.accepted_quantity,v_posting.unit_cost,
    'Full-lot release after independent quality approval'
  );

  update inventory.inventory_lots
  set quality_status='APPROVED'
  where inventory_lot_id=v_posting.returned_inventory_lot_id;

  perform inventory.post_inventory_movement(v_movement_id,gen_random_uuid(),p_actor_id);

  insert into sales.customer_return_quality_reviews(
    customer_return_inventory_posting_id,returned_inventory_lot_id,
    review_decision,review_notes,reviewed_by,release_movement_id,
    idempotency_key,request_fingerprint
  ) values (
    p_customer_return_inventory_posting_id,v_posting.returned_inventory_lot_id,
    'APPROVED_FOR_RESTOCK',btrim(p_review_notes),p_actor_id,v_movement_id,
    p_idempotency_key,v_fingerprint
  ) returning customer_return_quality_review_id into v_review_id;

  insert into sales.customer_return_quality_review_events(
    customer_return_quality_review_id,event_type,event_data,actor_id
  ) values
  (v_review_id,'APPROVED_FOR_RESTOCK',
   jsonb_build_object('lot_id',v_posting.returned_inventory_lot_id,
     'quantity',v_posting.accepted_quantity,'review_notes',btrim(p_review_notes)),p_actor_id),
  (v_review_id,'QUARANTINE_RELEASED',
   jsonb_build_object('movement_id',v_movement_id,
     'storage_location_id',v_balance.storage_location_id,
     'quantity_released',v_posting.accepted_quantity),p_actor_id);

  insert into sales.customer_return_events(
    customer_return_id,customer_return_line_id,event_type,event_data,actor_id
  )
  select rl.customer_return_id,rl.customer_return_line_id,
    'RETURN_QUALITY_APPROVED_FOR_RESTOCK',
    jsonb_build_object('quality_review_id',v_review_id,
      'inventory_lot_id',v_posting.returned_inventory_lot_id,
      'release_movement_id',v_movement_id,
      'quantity_released',v_posting.accepted_quantity),
    p_actor_id
  from sales.customer_return_lines rl
  where rl.customer_return_line_id=v_posting.customer_return_line_id;

  return v_movement_id;
end;
$function$;

revoke all on function sales.approve_customer_return_lot_for_restock(uuid,varchar,uuid,uuid,text)
  from public,anon,authenticated;
grant execute on function sales.approve_customer_return_lot_for_restock(uuid,varchar,uuid,uuid,text)
  to service_role;

commit;