
begin;

create table logistics.delivery_confirmation_requests (
  delivery_confirmation_request_id uuid primary key default gen_random_uuid(),
  idempotency_key uuid not null unique,
  delivery_record_id uuid not null unique references logistics.delivery_records(delivery_record_id) on delete restrict,
  dispatch_id uuid not null references logistics.dispatches(dispatch_id) on delete restrict,
  requested_by uuid not null references identity.profiles(user_id) on delete restrict,
  requested_at timestamptz not null default now()
);

create table logistics.delivery_confirmation_events (
  delivery_confirmation_event_id uuid primary key default gen_random_uuid(),
  delivery_record_id uuid not null references logistics.delivery_records(delivery_record_id) on delete restrict,
  event_type varchar(40) not null,
  event_at timestamptz not null default now(),
  actor_id uuid not null references identity.profiles(user_id) on delete restrict,
  event_data jsonb not null default '{}'::jsonb
);

create index delivery_confirmation_events_record_idx
  on logistics.delivery_confirmation_events(delivery_record_id, event_at);

alter table logistics.delivery_confirmation_requests enable row level security;
alter table logistics.delivery_confirmation_events enable row level security;
revoke all on logistics.delivery_confirmation_requests, logistics.delivery_confirmation_events
  from anon, authenticated;

create or replace function logistics.confirm_customer_delivery(
  p_dispatch_id uuid,
  p_idempotency_key uuid,
  p_delivery_number varchar,
  p_results jsonb,
  p_actor_id uuid,
  p_received_by_name varchar default null,
  p_receiver_role varchar default null,
  p_proof_reference text default null,
  p_notes text default null
) returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_existing logistics.delivery_confirmation_requests%rowtype;
  v_dispatch logistics.dispatches%rowtype;
  v_delivery_id uuid;
  v_item jsonb;
  v_dispatch_line_id uuid;
  v_accepted numeric(20,6);
  v_rejected numeric(20,6);
  v_disputed numeric(20,6);
  v_rejection_reason text;
  v_dispute_reason text;
  v_dispatch_qty numeric(20,6);
  v_already_recorded numeric(20,6);
  v_total_dispatch numeric(20,6);
  v_total_recorded numeric(20,6);
  v_line_count integer := 0;
  v_status varchar(24);
  v_now timestamptz := now();
begin
  if p_dispatch_id is null or p_idempotency_key is null or p_actor_id is null
     or nullif(btrim(p_delivery_number), '') is null then
    raise exception 'Dispatch, idempotency key, actor and delivery number are required';
  end if;

  if jsonb_typeof(p_results) <> 'array' or jsonb_array_length(p_results) = 0 then
    raise exception 'Delivery results must be a non-empty JSON array';
  end if;

  if not exists (select 1 from identity.profiles where user_id = p_actor_id) then
    raise exception 'Delivery actor is not a valid user profile';
  end if;

  select * into v_existing
  from logistics.delivery_confirmation_requests
  where idempotency_key = p_idempotency_key;

  if found then
    if v_existing.dispatch_id <> p_dispatch_id then
      raise exception 'Idempotency key already belongs to another dispatch';
    end if;
    return v_existing.delivery_record_id;
  end if;

  select * into v_dispatch
  from logistics.dispatches
  where dispatch_id = p_dispatch_id
  for update;

  if not found or v_dispatch.dispatch_status <> 'DISPATCHED' then
    raise exception 'Only a posted DISPATCHED order can be confirmed as delivered';
  end if;

  if exists (
    select 1 from jsonb_array_elements(p_results) x
    where jsonb_typeof(x) <> 'object'
       or not (x ? 'dispatch_line_id')
       or not (x ? 'accepted_quantity')
       or not (x ? 'rejected_quantity')
       or not (x ? 'disputed_quantity')
  ) then
    raise exception 'Each result requires dispatch_line_id and accepted, rejected and disputed quantities';
  end if;

  v_delivery_id := gen_random_uuid();

  insert into logistics.delivery_records (
    delivery_record_id, delivery_number, dispatch_id, delivery_status,
    attempted_at, received_by_name, receiver_role, proof_reference, notes, recorded_by
  ) values (
    v_delivery_id, p_delivery_number, p_dispatch_id, 'PENDING',
    v_now, p_received_by_name, p_receiver_role, p_proof_reference, p_notes, p_actor_id
  );

  for v_item in select value from jsonb_array_elements(p_results)
  loop
    v_dispatch_line_id := (v_item->>'dispatch_line_id')::uuid;
    v_accepted := coalesce((v_item->>'accepted_quantity')::numeric, 0);
    v_rejected := coalesce((v_item->>'rejected_quantity')::numeric, 0);
    v_disputed := coalesce((v_item->>'disputed_quantity')::numeric, 0);
    v_rejection_reason := nullif(btrim(v_item->>'rejection_reason'), '');
    v_dispute_reason := nullif(btrim(v_item->>'dispute_reason'), '');

    if v_accepted < 0 or v_rejected < 0 or v_disputed < 0
       or (v_accepted + v_rejected + v_disputed) <= 0 then
      raise exception 'Delivery quantities must be non-negative and total greater than zero';
    end if;
    if v_rejected > 0 and v_rejection_reason is null then
      raise exception 'A rejection reason is required for rejected quantity';
    end if;
    if v_disputed > 0 and v_dispute_reason is null then
      raise exception 'A dispute reason is required for disputed quantity';
    end if;

    select dispatch_quantity into v_dispatch_qty
    from logistics.dispatch_lines
    where dispatch_line_id = v_dispatch_line_id
      and dispatch_id = p_dispatch_id
    for update;

    if not found then
      raise exception 'Delivery result references a line outside this dispatch';
    end if;

    select coalesce(sum(accepted_quantity + rejected_quantity + disputed_quantity),0)
    into v_already_recorded
    from logistics.delivery_line_results dlr
    join logistics.delivery_records dr on dr.delivery_record_id = dlr.delivery_record_id
    where dlr.dispatch_line_id = v_dispatch_line_id;

    if v_already_recorded + v_accepted + v_rejected + v_disputed > v_dispatch_qty then
      raise exception 'Delivery result exceeds the remaining dispatched quantity';
    end if;

    insert into logistics.delivery_line_results (
      delivery_record_id, dispatch_line_id, accepted_quantity,
      rejected_quantity, disputed_quantity, rejection_reason, dispute_reason
    ) values (
      v_delivery_id, v_dispatch_line_id, v_accepted,
      v_rejected, v_disputed, v_rejection_reason, v_dispute_reason
    );

    v_line_count := v_line_count + 1;
  end loop;

  select coalesce(sum(dispatch_quantity),0)
  into v_total_dispatch
  from logistics.dispatch_lines
  where dispatch_id = p_dispatch_id;

  select coalesce(sum(dlr.accepted_quantity + dlr.rejected_quantity + dlr.disputed_quantity),0)
  into v_total_recorded
  from logistics.delivery_line_results dlr
  join logistics.dispatch_lines dl on dl.dispatch_line_id = dlr.dispatch_line_id
  where dl.dispatch_id = p_dispatch_id;

  if v_total_recorded > v_total_dispatch then
    raise exception 'Total confirmed delivery exceeds dispatched quantity';
  elsif v_total_recorded = v_total_dispatch then
    v_status := 'DELIVERED';
  else
    v_status := 'PARTIALLY_DELIVERED';
  end if;

  update logistics.delivery_records
  set delivery_status = v_status,
      delivered_at = case when v_status = 'DELIVERED' then v_now else null end
  where delivery_record_id = v_delivery_id;

  insert into logistics.delivery_confirmation_requests (
    idempotency_key, delivery_record_id, dispatch_id, requested_by
  ) values (
    p_idempotency_key, v_delivery_id, p_dispatch_id, p_actor_id
  );

  insert into logistics.delivery_confirmation_events (
    delivery_record_id, event_type, actor_id, event_data
  ) values (
    v_delivery_id, 'CUSTOMER_DELIVERY_CONFIRMED', p_actor_id,
    jsonb_build_object(
      'dispatch_id', p_dispatch_id,
      'delivery_status', v_status,
      'result_line_count', v_line_count,
      'accepted_quantity', (select coalesce(sum(accepted_quantity),0) from logistics.delivery_line_results where delivery_record_id=v_delivery_id),
      'rejected_quantity', (select coalesce(sum(rejected_quantity),0) from logistics.delivery_line_results where delivery_record_id=v_delivery_id),
      'disputed_quantity', (select coalesce(sum(disputed_quantity),0) from logistics.delivery_line_results where delivery_record_id=v_delivery_id)
    )
  );

  return v_delivery_id;
end;
$function$;

revoke all on function logistics.confirm_customer_delivery(uuid, uuid, varchar, jsonb, uuid, varchar, varchar, text, text)
  from public, anon, authenticated;

grant select, insert, update, delete on logistics.delivery_confirmation_requests,
  logistics.delivery_confirmation_events to service_role;
grant execute on function logistics.confirm_customer_delivery(uuid, uuid, varchar, jsonb, uuid, varchar, varchar, text, text)
  to service_role;

commit;
