begin;
alter table inventory.stock_adjustment_requests add column if not exists inventory_movement_id uuid references inventory.inventory_movements(inventory_movement_id) on delete restrict;
alter table inventory.stock_adjustment_requests add column if not exists posted_by uuid references identity.profiles(user_id) on delete restrict;
alter table inventory.stock_adjustment_requests add column if not exists posted_at timestamptz;

create table if not exists inventory.stock_adjustment_events(
 stock_adjustment_event_id uuid primary key default gen_random_uuid(),
 stock_adjustment_request_id uuid not null references inventory.stock_adjustment_requests(stock_adjustment_request_id) on delete restrict,
 event_type varchar(32) not null,
 actor_id uuid not null references identity.profiles(user_id) on delete restrict,
 event_reason text,
 event_data jsonb not null default '{}'::jsonb,
 created_at timestamptz not null default now()
);
alter table inventory.stock_adjustment_events enable row level security;
revoke all on inventory.stock_adjustment_events from public,anon,authenticated;

insert into identity.permissions(permission_code,permission_name,domain_code,resource_code,action_code,permission_description,is_sensitive)
values
('inventory.adjustments.approve','Approve or reject stock adjustments','INVENTORY','STOCK_ADJUSTMENTS','APPROVE','Independently approve or reject stock adjustment requests.',true),
('inventory.adjustments.post','Post approved stock adjustments','INVENTORY','STOCK_ADJUSTMENTS','POST','Post an independently approved stock adjustment through the inventory movement engine.',true)
on conflict(permission_code) do update set permission_name=excluded.permission_name,permission_description=excluded.permission_description,is_active=true,is_sensitive=excluded.is_sensitive;

create or replace function public.decide_inventory_adjustment_request(p_stock_adjustment_request_id uuid,p_decision text,p_reason text)
returns void language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_r inventory.stock_adjustment_requests%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('inventory.adjustments.approve',null) then raise exception 'Stock adjustment approval permission required' using errcode='42501'; end if;
 if p_decision not in ('APPROVE','REJECT') or length(btrim(coalesce(p_reason,'')))<5 then raise exception 'Decision and explanatory reason are required'; end if;
 select * into v_r from inventory.stock_adjustment_requests where stock_adjustment_request_id=p_stock_adjustment_request_id for update;
 if not found or v_r.request_status<>'PENDING' then raise exception 'Stock adjustment request is not pending'; end if;
 if v_r.requested_by=v_user then raise exception 'Requester cannot approve or reject their own stock adjustment'; end if;
 update inventory.stock_adjustment_requests set request_status=case when p_decision='APPROVE' then 'APPROVED' else 'REJECTED' end,
  approved_by=case when p_decision='APPROVE' then v_user else null end,
  approved_at=case when p_decision='APPROVE' then now() else null end
 where stock_adjustment_request_id=p_stock_adjustment_request_id;
 insert into inventory.stock_adjustment_events(stock_adjustment_request_id,event_type,actor_id,event_reason,event_data)
 values(p_stock_adjustment_request_id,case when p_decision='APPROVE' then 'APPROVED' else 'REJECTED' end,v_user,btrim(p_reason),jsonb_build_object('previous_status',v_r.request_status));
end;$f$;

create or replace function public.post_inventory_adjustment_request(p_stock_adjustment_request_id uuid,p_storage_location_id uuid,p_idempotency_key uuid)
returns uuid language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_r inventory.stock_adjustment_requests%rowtype;v_scope inventory.stock_scopes%rowtype;v_lot inventory.inventory_lots%rowtype;v_loc logistics.storage_locations%rowtype;v_movement uuid:=gen_random_uuid();v_type varchar(32);v_number varchar(48);
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('inventory.adjustments.post',null) then raise exception 'Stock adjustment posting permission required' using errcode='42501'; end if;
 if p_idempotency_key is null then raise exception 'Idempotency key is required'; end if;
 select * into v_r from inventory.stock_adjustment_requests where stock_adjustment_request_id=p_stock_adjustment_request_id for update;
 if not found then raise exception 'Stock adjustment request not found'; end if;
 if v_r.inventory_movement_id is not null then return v_r.inventory_movement_id; end if;
 if v_r.request_status<>'APPROVED' or v_r.approved_by is null then raise exception 'Only independently approved stock adjustments can be posted'; end if;
 if v_r.requested_by=v_user or v_r.approved_by=v_user then raise exception 'Requester and approver cannot post the same stock adjustment'; end if;
 if v_r.inventory_lot_id is null then raise exception 'Stock adjustment posting requires a specific inventory lot'; end if;
 select * into v_scope from inventory.stock_scopes where stock_scope_id=v_r.stock_scope_id for update;
 if not found then raise exception 'Stock scope not found'; end if;
 select * into v_lot from inventory.inventory_lots where inventory_lot_id=v_r.inventory_lot_id for update;
 if not found or v_lot.product_id<>v_scope.product_id or v_lot.product_variant_id is distinct from v_scope.product_variant_id or v_lot.warehouse_id<>v_scope.warehouse_id then raise exception 'Inventory lot does not match the selected stock scope'; end if;
 select l.* into v_loc from logistics.storage_locations l join logistics.warehouse_zones z on z.warehouse_zone_id=l.warehouse_zone_id
 where l.storage_location_id=p_storage_location_id and l.location_status='ACTIVE' and z.zone_status='ACTIVE' and z.warehouse_id=v_scope.warehouse_id for update of l;
 if not found then raise exception 'Active storage location in the stock scope warehouse is required'; end if;
 if v_r.adjustment_direction not in ('INCREASE','DECREASE') then raise exception 'Unsupported stock adjustment direction'; end if;
 if v_r.adjustment_direction='DECREASE' and not exists(select 1 from inventory.lot_balances b where b.inventory_lot_id=v_r.inventory_lot_id and b.storage_location_id=p_storage_location_id and b.on_hand_quantity-b.reserved_quantity-b.quarantined_quantity>=v_r.adjustment_quantity) then raise exception 'Insufficient unreserved and non-quarantined lot balance at the selected location'; end if;
 v_type:=case when v_r.adjustment_direction='INCREASE' then 'ADJUSTMENT_IN' else 'ADJUSTMENT_OUT' end;
 v_number:='ADJ-'||to_char(clock_timestamp(),'YYYYMMDD')||'-'||upper(substr(replace(v_movement::text,'-',''),1,8));
 insert into inventory.inventory_movements(inventory_movement_id,movement_number,movement_type,movement_status,movement_at,warehouse_id,reference_note,reason,created_by)
 values(v_movement,v_number,v_type,'APPROVED',now(),v_scope.warehouse_id,v_r.request_number,v_r.justification,v_r.requested_by);
 insert into inventory.inventory_movement_lines(inventory_movement_id,line_number,stock_scope_id,inventory_lot_id,from_storage_location_id,to_storage_location_id,quantity,unit_cost,extended_value,reason)
 values(v_movement,1,v_scope.stock_scope_id,v_r.inventory_lot_id,
  case when v_type='ADJUSTMENT_OUT' then p_storage_location_id end,
  case when v_type='ADJUSTMENT_IN' then p_storage_location_id end,
  v_r.adjustment_quantity,v_scope.moving_average_unit_cost,
  round(v_r.adjustment_quantity*v_scope.moving_average_unit_cost,4),v_r.justification);
 perform inventory.post_inventory_movement(v_movement,p_idempotency_key,v_user);
 update inventory.stock_adjustment_requests set request_status='POSTED',inventory_movement_id=v_movement,posted_by=v_user,posted_at=now()
 where stock_adjustment_request_id=p_stock_adjustment_request_id;
 insert into inventory.stock_adjustment_events(stock_adjustment_request_id,event_type,actor_id,event_reason,event_data)
 values(p_stock_adjustment_request_id,'POSTED',v_user,'Approved stock adjustment posted',jsonb_build_object('inventory_movement_id',v_movement,'movement_number',v_number,'storage_location_id',p_storage_location_id));
 return v_movement;
end;$f$;

revoke all on function public.decide_inventory_adjustment_request(uuid,text,text) from public,anon;
revoke all on function public.post_inventory_adjustment_request(uuid,uuid,uuid) from public,anon;
grant execute on function public.decide_inventory_adjustment_request(uuid,text,text) to authenticated;
grant execute on function public.post_inventory_adjustment_request(uuid,uuid,uuid) to authenticated;
commit;