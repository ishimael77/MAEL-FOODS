-- MAEL FOODS — Migration 0041
-- Controlled customer-return inventory intake with source-lot traceability.
begin;

create table if not exists sales.customer_return_inventory_postings (
  customer_return_inventory_posting_id uuid primary key default gen_random_uuid(),
  customer_return_line_id uuid not null unique
    references sales.customer_return_lines(customer_return_line_id) on delete restrict,
  source_inventory_lot_id uuid not null
    references inventory.inventory_lots(inventory_lot_id) on delete restrict,
  returned_inventory_lot_id uuid not null unique
    references inventory.inventory_lots(inventory_lot_id) on delete restrict,
  stock_scope_id uuid not null
    references inventory.stock_scopes(stock_scope_id) on delete restrict,
  inventory_movement_id uuid not null unique
    references inventory.inventory_movements(inventory_movement_id) on delete restrict,
  return_warehouse_id uuid not null
    references logistics.warehouses(warehouse_id) on delete restrict,
  return_storage_location_id uuid not null
    references logistics.storage_locations(storage_location_id) on delete restrict,
  accepted_quantity numeric(20,6) not null check (accepted_quantity > 0),
  unit_cost numeric(20,4) not null check (unit_cost >= 0),
  idempotency_key uuid not null unique,
  request_fingerprint text not null,
  posted_by uuid not null references identity.profiles(user_id) on delete restrict,
  posted_at timestamptz not null default now()
);

create index if not exists customer_return_inventory_source_lot_idx
  on sales.customer_return_inventory_postings(source_inventory_lot_id);

alter table sales.customer_return_inventory_postings enable row level security;
revoke all on sales.customer_return_inventory_postings from public, anon, authenticated;
grant select, insert, update on sales.customer_return_inventory_postings to service_role;

create or replace function sales.post_customer_return_inventory(
  p_customer_return_line_id uuid,
  p_return_warehouse_id uuid,
  p_return_storage_location_id uuid,
  p_source_inventory_lot_id uuid,
  p_idempotency_key uuid,
  p_actor_id uuid
) returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_line sales.customer_return_lines%rowtype;
  v_return sales.customer_returns%rowtype;
  v_invoice_line sales.customer_invoice_lines%rowtype;
  v_order_line sales.sales_order_lines%rowtype;
  v_source_lot inventory.inventory_lots%rowtype;
  v_scope inventory.stock_scopes%rowtype;
  v_posting sales.customer_return_inventory_postings%rowtype;
  v_existing sales.customer_return_inventory_postings%rowtype;
  v_source_qty numeric(20,6);
  v_previously_returned numeric(20,6);
  v_unit_cost numeric(20,4);
  v_fingerprint text;
  v_lot_id uuid;
  v_movement_id uuid;
  v_movement_line_id uuid;
  v_scope_id uuid;
  v_movement_number text;
  v_lot_code text;
begin
  if p_customer_return_line_id is null or p_return_warehouse_id is null
     or p_return_storage_location_id is null or p_source_inventory_lot_id is null
     or p_idempotency_key is null or p_actor_id is null then
    raise exception 'Return line, warehouse, location, source lot, idempotency key and actor are required';
  end if;
  if not exists(select 1 from identity.profiles where user_id=p_actor_id) then
    raise exception 'Valid posting actor required';
  end if;

  v_fingerprint := md5(concat_ws('|',p_customer_return_line_id,p_return_warehouse_id,
    p_return_storage_location_id,p_source_inventory_lot_id));

  -- Replay checks precede mutable workflow-state checks.
  select * into v_existing
  from sales.customer_return_inventory_postings
  where idempotency_key=p_idempotency_key;
  if found then
    if v_existing.request_fingerprint<>v_fingerprint then
      raise exception 'Idempotency key reused with different return inventory data';
    end if;
    return v_existing.inventory_movement_id;
  end if;

  select * into v_line
  from sales.customer_return_lines
  where customer_return_line_id=p_customer_return_line_id
  for update;
  if not found or v_line.inspected_at is null or v_line.accepted_quantity<=0 then
    raise exception 'Only an inspected return line with accepted quantity can enter inventory';
  end if;
  if v_line.inventory_disposition not in ('QUARANTINE_FOR_REVIEW','RESTOCK_AFTER_QA') then
    raise exception 'This return disposition is not eligible for warehouse inventory intake';
  end if;

  select * into v_return
  from sales.customer_returns
  where customer_return_id=v_line.customer_return_id
  for update;
  if not found or v_return.return_status not in ('ACCEPTED','PARTIALLY_ACCEPTED','CREDITED') then
    raise exception 'Return must be fully inspected and accepted before inventory intake';
  end if;

  select * into v_invoice_line
  from sales.customer_invoice_lines
  where customer_invoice_line_id=v_line.customer_invoice_line_id;
  select * into v_order_line
  from sales.sales_order_lines
  where sales_order_line_id=v_invoice_line.sales_order_line_id;
  if not found then raise exception 'Source sales order line was not found'; end if;

  select * into v_source_lot
  from inventory.inventory_lots
  where inventory_lot_id=p_source_inventory_lot_id
    and product_id=v_order_line.product_id
    and product_variant_id is not distinct from v_order_line.product_variant_id
  for update;
  if not found then raise exception 'Source lot does not match the invoiced product and variant'; end if;

  -- A return must be tied to a posted warehouse dispatch issue for the same
  -- sales-order line and original lot. Direct-supplier deliveries require a
  -- separate approved valuation workflow and are deliberately not guessed here.
  select coalesce(sum(dl.dispatch_quantity),0),
         case when sum(mvl.quantity)>0
           then round(sum(mvl.extended_value)/sum(mvl.quantity),4)
           else null end
    into v_source_qty,v_unit_cost
  from logistics.dispatch_lines dl
  join inventory.inventory_movement_lines mvl
    on mvl.inventory_movement_line_id=dl.inventory_movement_line_id
  join inventory.inventory_movements mv
    on mv.inventory_movement_id=mvl.inventory_movement_id
  where dl.sales_order_line_id=v_order_line.sales_order_line_id
    and mvl.inventory_lot_id=p_source_inventory_lot_id
    and mv.movement_type='ISSUE'
    and mv.movement_status='POSTED';

  if v_source_qty<=0 or v_unit_cost is null then
    raise exception 'No posted source dispatch cost exists for this invoice line and source lot';
  end if;

  select coalesce(sum(accepted_quantity),0)
    into v_previously_returned
  from sales.customer_return_inventory_postings
  where source_inventory_lot_id=p_source_inventory_lot_id
    and customer_return_line_id in (
      select rl.customer_return_line_id
      from sales.customer_return_lines rl
      join sales.customer_returns r using(customer_return_id)
      join sales.customer_invoice_lines il
        on il.customer_invoice_line_id=rl.customer_invoice_line_id
      where il.sales_order_line_id=v_order_line.sales_order_line_id
        and r.return_status<>'CANCELLED'
    );

  if v_previously_returned+v_line.accepted_quantity>v_source_qty then
    raise exception 'Cumulative returned quantity exceeds posted dispatch quantity for the source lot';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(
    v_order_line.product_id::text||':'||coalesce(v_order_line.product_variant_id::text,'-')
    ||':'||p_return_warehouse_id::text,0));

  if not exists(
    select 1
    from logistics.storage_locations sl
    join logistics.warehouse_zones wz using(warehouse_zone_id)
    where sl.storage_location_id=p_return_storage_location_id
      and sl.location_status='ACTIVE'
      and wz.warehouse_id=p_return_warehouse_id
      and wz.zone_status='ACTIVE'
      and wz.zone_type in ('RETURNS','QUARANTINE')
  ) then
    raise exception 'Return location must be active in a RETURNS or QUARANTINE zone of the selected warehouse';
  end if;

  select * into v_scope
  from inventory.stock_scopes
  where product_id=v_order_line.product_id
    and warehouse_id=p_return_warehouse_id
    and product_variant_id is not distinct from v_order_line.product_variant_id
  for update;

  if not found then
    insert into inventory.stock_scopes(
      product_id,product_variant_id,warehouse_id,base_unit_id
    ) values (
      v_order_line.product_id,v_order_line.product_variant_id,
      p_return_warehouse_id,v_order_line.unit_id
    )
    returning * into v_scope;
  elsif v_scope.base_unit_id<>v_order_line.unit_id then
    raise exception 'Return product unit does not match the warehouse stock scope base unit';
  end if;

  v_scope_id:=v_scope.stock_scope_id;
  v_lot_id:=gen_random_uuid();
  v_movement_id:=gen_random_uuid();
  v_movement_line_id:=gen_random_uuid();
  v_lot_code:='RET-'||upper(replace(v_lot_id::text,'-',''));
  v_movement_number:='RTN-'||upper(replace(v_movement_id::text,'-',''));

  insert into inventory.inventory_lots(
    inventory_lot_id,lot_code,product_id,product_variant_id,warehouse_id,
    supplier_organisation_id,supplier_batch_reference,manufacture_date,
    received_date,expiry_date,lot_status,quality_status,source_goods_receipt_line_id
  ) values (
    v_lot_id,v_lot_code,v_source_lot.product_id,v_source_lot.product_variant_id,
    p_return_warehouse_id,v_source_lot.supplier_organisation_id,
    v_source_lot.supplier_batch_reference,v_source_lot.manufacture_date,
    current_date,v_source_lot.expiry_date,'QUARANTINED','PENDING',
    v_source_lot.source_goods_receipt_line_id
  );

  insert into inventory.inventory_movements(
    inventory_movement_id,movement_number,movement_type,movement_status,
    movement_at,warehouse_id,reference_note,reason,created_by
  ) values (
    v_movement_id,v_movement_number,'RETURN','APPROVED',now(),
    p_return_warehouse_id,v_return.return_number,
    'Customer return intake; source lot '||v_source_lot.lot_code,p_actor_id
  );

  insert into inventory.inventory_movement_lines(
    inventory_movement_line_id,inventory_movement_id,line_number,
    stock_scope_id,inventory_lot_id,to_storage_location_id,
    quantity,unit_cost,reason
  ) values (
    v_movement_line_id,v_movement_id,1,v_scope_id,v_lot_id,
    p_return_storage_location_id,v_line.accepted_quantity,v_unit_cost,
    'Accepted customer return; held in quarantine pending final QA'
  );

  perform inventory.post_inventory_movement(v_movement_id,gen_random_uuid(),p_actor_id);

  insert into sales.customer_return_inventory_postings(
    customer_return_line_id,source_inventory_lot_id,returned_inventory_lot_id,
    stock_scope_id,inventory_movement_id,return_warehouse_id,
    return_storage_location_id,accepted_quantity,unit_cost,
    idempotency_key,request_fingerprint,posted_by
  ) values (
    p_customer_return_line_id,p_source_inventory_lot_id,v_lot_id,
    v_scope_id,v_movement_id,p_return_warehouse_id,
    p_return_storage_location_id,v_line.accepted_quantity,v_unit_cost,
    p_idempotency_key,v_fingerprint,p_actor_id
  ) returning * into v_posting;

  insert into sales.customer_return_events(
    customer_return_id,customer_return_line_id,event_type,event_data,actor_id
  ) values (
    v_return.customer_return_id,p_customer_return_line_id,
    'RETURN_INVENTORY_RECEIVED',
    jsonb_build_object(
      'inventory_movement_id',v_movement_id,
      'returned_inventory_lot_id',v_lot_id,
      'source_inventory_lot_id',p_source_inventory_lot_id,
      'warehouse_id',p_return_warehouse_id,
      'storage_location_id',p_return_storage_location_id,
      'quantity',v_line.accepted_quantity,
      'unit_cost',v_unit_cost,
      'inventory_status','QUARANTINED'
    ),p_actor_id
  );

  return v_movement_id;
end;
$function$;

revoke all on function sales.post_customer_return_inventory(uuid,uuid,uuid,uuid,uuid,uuid)
  from public, anon, authenticated;
grant execute on function sales.post_customer_return_inventory(uuid,uuid,uuid,uuid,uuid,uuid)
  to service_role;

commit;