-- MAEL FOODS Migration 0029: Goods Receipt / GRNI Accounting
-- Recognises posted supplier receipts as inventory with a corresponding GRNI liability.
-- This creates a DRAFT journal only; maker-checker approval and posting remain separate.
begin;

create table finance.goods_receipt_gl_build_events (
  event_id uuid primary key default gen_random_uuid(),
  inventory_movement_id uuid not null references inventory.inventory_movements(inventory_movement_id) on delete restrict,
  ledger_book_id uuid not null references finance.ledger_books(ledger_book_id) on delete restrict,
  journal_id uuid not null references finance.journal_entries(journal_id) on delete restrict,
  idempotency_key uuid not null unique,
  request_fingerprint text not null,
  receipt_currency_code varchar(3) not null references core.currencies(currency_code) on delete restrict,
  receipt_value numeric(20,4) not null check (receipt_value > 0),
  exchange_rate numeric(20,10) not null check (exchange_rate > 0),
  actor_id uuid not null references identity.profiles(user_id) on delete restrict,
  created_at timestamptz not null default now(),
  constraint goods_receipt_gl_movement_uq unique(inventory_movement_id),
  constraint goods_receipt_gl_journal_uq unique(journal_id)
);

create or replace function finance.build_goods_receipt_journal_draft(
  p_ledger_book_id uuid,
  p_inventory_movement_id uuid,
  p_journal_number varchar,
  p_exchange_rate numeric,
  p_idempotency_key uuid,
  p_actor_id uuid
) returns uuid
language plpgsql
security definer
set search_path=''
as $$
declare
  m inventory.inventory_movements%rowtype;
  gr procurement.goods_receipts%rowtype;
  po procurement.purchase_orders%rowtype;
  wh logistics.warehouses%rowtype;
  existing finance.goods_receipt_gl_build_events%rowtype;
  v_value numeric(20,4);
  v_currency varchar(3);
  v_fingerprint text;
  v_lines jsonb;
  v_journal_id uuid;
  v_line_count integer;
begin
  if p_ledger_book_id is null or p_inventory_movement_id is null
     or nullif(btrim(p_journal_number),'') is null
     or p_exchange_rate is null or p_exchange_rate<=0
     or p_idempotency_key is null or p_actor_id is null then
    raise exception 'Ledger book, posted receipt movement, journal number, FX rate, idempotency key and actor are required';
  end if;

  if not exists(select 1 from identity.profiles where user_id=p_actor_id) then
    raise exception 'Valid actor required';
  end if;

  select * into m
  from inventory.inventory_movements
  where inventory_movement_id=p_inventory_movement_id
  for update;

  if not found or m.movement_type<>'RECEIPT' or m.movement_status<>'POSTED'
     or m.goods_receipt_id is null then
    raise exception 'Only a posted RECEIPT inventory movement linked to a goods receipt can be journalised';
  end if;

  select * into gr
  from procurement.goods_receipts
  where goods_receipt_id=m.goods_receipt_id
  for update;

  if not found then
    raise exception 'Linked goods receipt does not exist';
  end if;

  select * into po
  from procurement.purchase_orders
  where purchase_order_id=gr.purchase_order_id
  for update;

  if not found or po.supplier_organisation_id<>gr.supplier_organisation_id then
    raise exception 'Goods receipt supplier must match its purchase order';
  end if;

  select * into wh
  from logistics.warehouses
  where warehouse_id=m.warehouse_id;

  if not found or wh.organisation_id is null then
    raise exception 'Receipt warehouse must be assigned to a purchasing organisation';
  end if;

  if not exists(
    select 1 from finance.ledger_books lb
    where lb.ledger_book_id=p_ledger_book_id
      and lb.organisation_id=wh.organisation_id
      and lb.book_status='ACTIVE'
  ) then
    raise exception 'Active ledger book must belong to the receipt warehouse organisation';
  end if;

  select count(*), round(coalesce(sum(ml.extended_value),0),4)
  into v_line_count,v_value
  from inventory.inventory_movement_lines ml
  join procurement.goods_receipt_lines grl
    on grl.goods_receipt_line_id=ml.goods_receipt_line_id
  where ml.inventory_movement_id=m.inventory_movement_id
    and grl.goods_receipt_id=gr.goods_receipt_id
    and ml.inventory_lot_id is not null
    and ml.unit_cost is not null
    and ml.extended_value is not null;

  if v_line_count=0 or v_value<=0 then
    raise exception 'Posted receipt must contain valued movement lines linked to its goods receipt lines';
  end if;

  if exists(
    select 1
    from inventory.inventory_movement_lines ml
    left join procurement.goods_receipt_lines grl
      on grl.goods_receipt_line_id=ml.goods_receipt_line_id
    where ml.inventory_movement_id=m.inventory_movement_id
      and (grl.goods_receipt_line_id is null
        or grl.goods_receipt_id<>gr.goods_receipt_id
        or ml.inventory_lot_id is null
        or ml.unit_cost is null
        or ml.extended_value is null
        or round(ml.extended_value,4)<>round(ml.quantity*ml.unit_cost,4))
  ) then
    raise exception 'Every receipt movement line must reconcile to its goods receipt line and extended inventory cost';
  end if;

  v_currency:=po.currency_code;
  v_fingerprint:=md5(concat_ws('|',p_ledger_book_id::text,p_inventory_movement_id::text,
    p_journal_number,p_exchange_rate::text));

  select * into existing
  from finance.goods_receipt_gl_build_events
  where inventory_movement_id=p_inventory_movement_id
  for update;

  if found then
    if existing.idempotency_key<>p_idempotency_key
       or existing.request_fingerprint<>v_fingerprint then
      raise exception 'Goods receipt movement already has a journal build with different inputs';
    end if;
    return existing.journal_id;
  end if;

  v_lines:=jsonb_build_array(
    jsonb_build_object(
      'account_role_code','INVENTORY',
      'description','Inventory recognised on posted goods receipt '||gr.goods_receipt_number,
      'debit',v_value
    ),
    jsonb_build_object(
      'account_role_code','GOODS_RECEIVED_NOT_INVOICED',
      'description','Goods received not invoiced — '||gr.goods_receipt_number,
      'credit',v_value
    )
  );

  v_journal_id:=finance.build_subledger_journal_draft(
    p_ledger_book_id,
    'INVENTORY_MOVEMENT',
    m.inventory_movement_id,
    'MOVEMENT_POSTED',
    p_journal_number,
    m.movement_at::date,
    'Goods receipt inventory recognition — '||gr.goods_receipt_number,
    v_currency,
    p_exchange_rate,
    v_lines,
    p_idempotency_key,
    p_actor_id
  );

  insert into finance.goods_receipt_gl_build_events(
    inventory_movement_id,ledger_book_id,journal_id,idempotency_key,
    request_fingerprint,receipt_currency_code,receipt_value,exchange_rate,actor_id
  ) values (
    m.inventory_movement_id,p_ledger_book_id,v_journal_id,p_idempotency_key,
    v_fingerprint,v_currency,v_value,p_exchange_rate,p_actor_id
  );

  return v_journal_id;
end;
$$;

alter table finance.goods_receipt_gl_build_events enable row level security;
revoke all on finance.goods_receipt_gl_build_events from public,anon,authenticated;
grant select,insert on finance.goods_receipt_gl_build_events to service_role;

revoke all on function finance.build_goods_receipt_journal_draft(uuid,uuid,character varying,numeric,uuid,uuid)
  from public,anon,authenticated;
grant execute on function finance.build_goods_receipt_journal_draft(uuid,uuid,character varying,numeric,uuid,uuid)
  to service_role;

commit;