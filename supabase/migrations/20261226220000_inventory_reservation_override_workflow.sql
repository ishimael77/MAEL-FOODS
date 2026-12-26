begin;
alter table inventory.reservation_overrides
 add column if not exists override_status varchar(20) not null default 'PENDING',
 add column if not exists decision_note text,
 add column if not exists applied_by uuid references identity.profiles(user_id) on delete restrict,
 add column if not exists applied_at timestamptz;
alter table inventory.reservation_overrides
 add constraint reservation_overrides_status_check check(override_status in ('PENDING','APPROVED','REJECTED','APPLIED'));
create unique index if not exists reservation_overrides_one_open_per_reservation
 on inventory.reservation_overrides(stock_reservation_id)
 where override_status in ('PENDING','APPROVED');

insert into identity.permissions(permission_code,permission_name,domain_code,resource_code,action_code,permission_description,is_sensitive)
values
('inventory.stock.reservation.override.request','Request reservation override','INVENTORY','RESERVATIONS','OVERRIDE_REQUEST','Request a documented manual release of an existing stock reservation.',true),
('inventory.stock.reservation.override.approve','Approve reservation override','INVENTORY','RESERVATIONS','OVERRIDE_APPROVE','Independently approve or reject a manual reservation release request.',true),
('inventory.stock.reservation.override.apply','Apply reservation override','INVENTORY','RESERVATIONS','OVERRIDE_APPLY','Apply an approved reservation release and update reserved balances.',true)
on conflict(permission_code) do update set permission_name=excluded.permission_name,permission_description=excluded.permission_description,is_active=true,is_sensitive=excluded.is_sensitive;

create or replace function public.list_inventory_reservation_overrides()
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('inventory.stock.read',null) then raise exception 'Inventory read permission required' using errcode='42501'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object(
  'reservation_override_id',o.reservation_override_id,'stock_reservation_id',o.stock_reservation_id,
  'reservation_number',r.reservation_number,'override_type',o.override_type,'reason',o.reason,
  'override_status',o.override_status,'requested_by',o.requested_by,'approved_by',o.approved_by,
  'approved_at',o.approved_at,'decision_note',o.decision_note,'applied_by',o.applied_by,'applied_at',o.applied_at
 ) order by o.created_at desc) from inventory.reservation_overrides o
 join inventory.stock_reservations r on r.stock_reservation_id=o.stock_reservation_id),'[]'::jsonb);
end;$function$;

create or replace function public.request_inventory_reservation_release(p_stock_reservation_id uuid,p_reason text)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid();v_id uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('inventory.stock.reservation.override.request',null) then raise exception 'Reservation override request permission required' using errcode='42501'; end if;
 if length(btrim(coalesce(p_reason,'')))<5 then raise exception 'A documented reason of at least five characters is required'; end if;
 if not exists(select 1 from inventory.stock_reservations r where r.stock_reservation_id=p_stock_reservation_id and r.reservation_status in ('ACTIVE','PARTIALLY_RELEASED')) then raise exception 'Only active reservations can be manually released'; end if;
 if exists(select 1 from inventory.reservation_overrides o where o.stock_reservation_id=p_stock_reservation_id and o.override_status in ('PENDING','APPROVED')) then raise exception 'An open override request already exists for this reservation'; end if;
 insert into inventory.reservation_overrides(stock_reservation_id,override_type,reason,requested_by,override_status)
 values(p_stock_reservation_id,'MANUAL_RELEASE',btrim(p_reason),v_user,'PENDING')
 returning reservation_override_id into v_id;
 return v_id;
end;$function$;

create or replace function public.decide_inventory_reservation_override(p_reservation_override_id uuid,p_decision text,p_note text)
returns void language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid();v_override inventory.reservation_overrides%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('inventory.stock.reservation.override.approve',null) then raise exception 'Reservation override approval permission required' using errcode='42501'; end if;
 if p_decision not in ('APPROVE','REJECT') or length(btrim(coalesce(p_note,'')))<5 then raise exception 'Decision and explanatory note are required'; end if;
 select * into v_override from inventory.reservation_overrides where reservation_override_id=p_reservation_override_id for update;
 if not found or v_override.override_status<>'PENDING' then raise exception 'Override request is not pending'; end if;
 if v_override.requested_by=v_user then raise exception 'Requester cannot approve or reject their own override'; end if;
 update inventory.reservation_overrides set override_status=case when p_decision='APPROVE' then 'APPROVED' else 'REJECTED' end,
  approved_by=case when p_decision='APPROVE' then v_user else null end,
  approved_at=case when p_decision='APPROVE' then now() else null end,
  decision_note=btrim(p_note)
 where reservation_override_id=p_reservation_override_id;
end;$function$;

create or replace function public.apply_inventory_reservation_override(p_reservation_override_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid();v_override inventory.reservation_overrides%rowtype;v_res inventory.stock_reservations%rowtype;
 v_alloc record;v_remaining numeric(20,6);v_total numeric(20,6):=0;v_consumed numeric(20,6):=0;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('inventory.stock.reservation.override.apply',null) then raise exception 'Reservation override apply permission required' using errcode='42501'; end if;
 select * into v_override from inventory.reservation_overrides where reservation_override_id=p_reservation_override_id for update;
 if not found or v_override.override_status<>'APPROVED' or v_override.override_type<>'MANUAL_RELEASE' then raise exception 'Only an approved manual-release override can be applied'; end if;
 if v_override.requested_by=v_user then raise exception 'Requester cannot apply their own override'; end if;
 select * into v_res from inventory.stock_reservations where stock_reservation_id=v_override.stock_reservation_id for update;
 if not found or v_res.reservation_status not in ('ACTIVE','PARTIALLY_RELEASED') then raise exception 'Reservation is no longer active'; end if;
 for v_alloc in select * from inventory.stock_reservation_allocations where stock_reservation_id=v_res.stock_reservation_id and allocation_status in ('ACTIVE','PARTIALLY_CONSUMED','PARTIALLY_RELEASED') for update
 loop
  v_remaining:=v_alloc.allocated_quantity-v_alloc.consumed_quantity-v_alloc.released_quantity;
  if v_remaining<=0 then continue; end if;
  update inventory.lot_balances set reserved_quantity=reserved_quantity-v_remaining,updated_at=now()
   where inventory_lot_id=v_alloc.inventory_lot_id and storage_location_id=v_alloc.storage_location_id
    and reserved_quantity>=v_remaining;
  if not found then raise exception 'Reserved lot balance changed; manual release cannot be applied'; end if;
  update inventory.stock_scopes set reserved_quantity=reserved_quantity-v_remaining,updated_at=now()
   where stock_scope_id=v_alloc.stock_scope_id and reserved_quantity>=v_remaining;
  if not found then raise exception 'Reserved stock scope balance changed; manual release cannot be applied'; end if;
  update inventory.stock_reservation_allocations set released_quantity=released_quantity+v_remaining,
   allocation_status=case when consumed_quantity>0 then 'PARTIALLY_RELEASED' else 'RELEASED' end
  where stock_reservation_allocation_id=v_alloc.stock_reservation_allocation_id;
  v_total:=v_total+v_remaining;v_consumed:=v_consumed+v_alloc.consumed_quantity;
 end loop;
 update inventory.stock_reservations set reservation_status=case when v_consumed>0 then 'PARTIALLY_RELEASED' else 'RELEASED' end,
  released_at=now(),release_reason=v_override.reason
 where stock_reservation_id=v_res.stock_reservation_id;
 update inventory.reservation_overrides set override_status='APPLIED',applied_by=v_user,applied_at=now()
 where reservation_override_id=p_reservation_override_id;
 return jsonb_build_object('reservation_override_id',p_reservation_override_id,'reservation_status',case when v_consumed>0 then 'PARTIALLY_RELEASED' else 'RELEASED' end,'released_quantity',v_total);
end;$function$;

revoke all on function public.list_inventory_reservation_overrides() from public,anon;
revoke all on function public.request_inventory_reservation_release(uuid,text) from public,anon;
revoke all on function public.decide_inventory_reservation_override(uuid,text,text) from public,anon;
revoke all on function public.apply_inventory_reservation_override(uuid) from public,anon;
grant execute on function public.list_inventory_reservation_overrides() to authenticated;
grant execute on function public.request_inventory_reservation_release(uuid,text) to authenticated;
grant execute on function public.decide_inventory_reservation_override(uuid,text,text) to authenticated;
grant execute on function public.apply_inventory_reservation_override(uuid) to authenticated;
comment on function public.apply_inventory_reservation_override(uuid) is 'Applies an independently approved manual release, updating lot and scope reserved balances with row locks and an audit record.';
commit;