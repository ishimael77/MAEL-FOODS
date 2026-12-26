begin;
create table if not exists inventory.cycle_counts(
 cycle_count_id uuid primary key default gen_random_uuid(),
 count_number varchar(40) not null unique,
 warehouse_id uuid not null references logistics.warehouses(warehouse_id) on delete restrict,
 count_status varchar(24) not null default 'IN_PROGRESS' check(count_status in ('IN_PROGRESS','SUBMITTED','CANCELLED')),
 started_by uuid not null references identity.profiles(user_id) on delete restrict,
 started_at timestamptz not null default now(),
 submitted_by uuid references identity.profiles(user_id) on delete restrict,
 submitted_at timestamptz,
 notes text
);
create table if not exists inventory.cycle_count_lines(
 cycle_count_line_id uuid primary key default gen_random_uuid(),
 cycle_count_id uuid not null references inventory.cycle_counts(cycle_count_id) on delete restrict,
 stock_scope_id uuid not null references inventory.stock_scopes(stock_scope_id) on delete restrict,
 system_quantity_snapshot numeric(20,6) not null check(system_quantity_snapshot>=0),
 counted_quantity numeric(20,6) check(counted_quantity>=0),
 variance_quantity numeric(20,6),
 line_status varchar(24) not null default 'PENDING' check(line_status in ('PENDING','COUNTED','MATCHED','ADJUSTMENT_REQUESTED')),
 counted_by uuid references identity.profiles(user_id) on delete restrict,
 counted_at timestamptz,
 count_notes text,
 adjustment_request_id uuid references inventory.stock_adjustment_requests(stock_adjustment_request_id) on delete restrict,
 created_at timestamptz not null default now(),
 unique(cycle_count_id,stock_scope_id),
 unique(adjustment_request_id)
);
create index if not exists cycle_counts_warehouse_status_idx on inventory.cycle_counts(warehouse_id,count_status,started_at desc);
create index if not exists cycle_count_lines_count_idx on inventory.cycle_count_lines(cycle_count_id,line_status);

alter table inventory.cycle_counts enable row level security;
alter table inventory.cycle_count_lines enable row level security;
revoke all on inventory.cycle_counts,inventory.cycle_count_lines from public,anon,authenticated;

insert into identity.permissions(permission_code,permission_name,domain_code,resource_code,action_code,permission_description,is_sensitive)
values
('inventory.cycle_counts.create','Create and record cycle counts','INVENTORY','CYCLE_COUNTS','CREATE','Start cycle counts and record physical quantities.',false),
('inventory.cycle_counts.read','View cycle count sessions','INVENTORY','CYCLE_COUNTS','READ','View cycle count sessions and linked adjustment requests.',false)
on conflict(permission_code) do update set permission_name=excluded.permission_name,permission_description=excluded.permission_description,is_active=true,is_sensitive=excluded.is_sensitive;

create or replace function public.list_inventory_cycle_count_candidates(p_warehouse_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('inventory.stock.read',null) or not public.has_permission('inventory.cycle_counts.create',null) then raise exception 'Inventory read and cycle-count create permissions are required' using errcode='42501'; end if;
 if not exists(select 1 from logistics.warehouses where warehouse_id=p_warehouse_id and warehouse_status='ACTIVE') then raise exception 'Active warehouse required'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object(
  'stock_scope_id',s.stock_scope_id,'product_id',s.product_id,'product_name',p.product_name,
  'product_code',p.product_code,'warehouse_id',s.warehouse_id,'warehouse_name',w.warehouse_name,
  'unit_id',s.base_unit_id,'unit_name',u.unit_name,'system_quantity',s.on_hand_quantity,
  'reserved_quantity',s.reserved_quantity,'quarantined_quantity',s.quarantined_quantity
 ) order by p.product_name)
 from inventory.stock_scopes s join catalog.products p on p.product_id=s.product_id
 join logistics.warehouses w on w.warehouse_id=s.warehouse_id
 join core.measurement_units u on u.unit_id=s.base_unit_id
 where s.warehouse_id=p_warehouse_id
 and not exists(select 1 from inventory.cycle_count_lines cl join inventory.cycle_counts cc on cc.cycle_count_id=cl.cycle_count_id where cl.stock_scope_id=s.stock_scope_id and cc.count_status='IN_PROGRESS')
 ),'[]'::jsonb);
end;$function$;

create or replace function public.create_inventory_cycle_count(p_warehouse_id uuid,p_stock_scope_ids uuid[],p_notes text default null)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid();v_id uuid:=gen_random_uuid();v_number varchar(40);v_scope record;v_count integer:=0;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('inventory.cycle_counts.create',null) or not public.has_permission('inventory.stock.read',null) then raise exception 'Inventory read and cycle-count create permissions are required' using errcode='42501'; end if;
 if p_stock_scope_ids is null or cardinality(p_stock_scope_ids)=0 then raise exception 'Select at least one stock scope'; end if;
 if cardinality(p_stock_scope_ids)<>(select count(distinct x) from unnest(p_stock_scope_ids) x) then raise exception 'Duplicate stock scopes are not allowed'; end if;
 if not exists(select 1 from logistics.warehouses where warehouse_id=p_warehouse_id and warehouse_status='ACTIVE') then raise exception 'Active warehouse required'; end if;
 v_number:='CC-'||to_char(clock_timestamp(),'YYYYMMDD')||'-'||upper(substr(replace(v_id::text,'-',''),1,8));
 insert into inventory.cycle_counts(cycle_count_id,count_number,warehouse_id,started_by,notes)
 values(v_id,v_number,p_warehouse_id,v_user,nullif(btrim(p_notes),'' ));
 for v_scope in select s.stock_scope_id,s.on_hand_quantity from inventory.stock_scopes s
  where s.stock_scope_id=any(p_stock_scope_ids) and s.warehouse_id=p_warehouse_id order by s.stock_scope_id for update
 loop
  insert into inventory.cycle_count_lines(cycle_count_id,stock_scope_id,system_quantity_snapshot)
  values(v_id,v_scope.stock_scope_id,v_scope.on_hand_quantity);
  v_count:=v_count+1;
 end loop;
 if v_count<>cardinality(p_stock_scope_ids) then raise exception 'One or more selected stock scopes do not belong to this warehouse'; end if;
 return v_id;
end;$function$;

create or replace function public.list_inventory_cycle_counts()
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('inventory.cycle_counts.read',null) and not public.has_permission('inventory.cycle_counts.create',null) then raise exception 'Cycle-count read permission required' using errcode='42501'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object(
  'cycle_count_id',cc.cycle_count_id,'count_number',cc.count_number,'warehouse_id',cc.warehouse_id,
  'warehouse_name',w.warehouse_name,'count_status',cc.count_status,'started_by',cc.started_by,
  'started_at',cc.started_at,'submitted_by',cc.submitted_by,'submitted_at',cc.submitted_at,'notes',cc.notes,
  'lines',(select coalesce(jsonb_agg(jsonb_build_object(
   'cycle_count_line_id',cl.cycle_count_line_id,'stock_scope_id',cl.stock_scope_id,
   'product_name',p.product_name,'product_code',p.product_code,'unit_name',u.unit_name,
   'system_quantity_snapshot',cl.system_quantity_snapshot,'counted_quantity',cl.counted_quantity,
   'variance_quantity',cl.variance_quantity,'line_status',cl.line_status,'count_notes',cl.count_notes,
   'adjustment_request_id',cl.adjustment_request_id
  ) order by p.product_name),'[]'::jsonb) from inventory.cycle_count_lines cl
   join inventory.stock_scopes s on s.stock_scope_id=cl.stock_scope_id
   join catalog.products p on p.product_id=s.product_id
   join core.measurement_units u on u.unit_id=s.base_unit_id
   where cl.cycle_count_id=cc.cycle_count_id)
 ) order by cc.started_at desc) from inventory.cycle_counts cc
 join logistics.warehouses w on w.warehouse_id=cc.warehouse_id),'[]'::jsonb);
end;$function$;

create or replace function public.record_inventory_cycle_count_line(p_cycle_count_line_id uuid,p_counted_quantity numeric,p_notes text default null)
returns void language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid();v_cc inventory.cycle_counts%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('inventory.cycle_counts.create',null) then raise exception 'Cycle-count create permission required' using errcode='42501'; end if;
 if p_counted_quantity is null or p_counted_quantity<0 then raise exception 'Counted quantity cannot be negative'; end if;
 select cc.* into v_cc from inventory.cycle_counts cc join inventory.cycle_count_lines cl on cl.cycle_count_id=cc.cycle_count_id where cl.cycle_count_line_id=p_cycle_count_line_id for update of cc;
 if not found or v_cc.count_status<>'IN_PROGRESS' then raise exception 'Cycle count is not open for recording'; end if;
 update inventory.cycle_count_lines set counted_quantity=p_counted_quantity,
  variance_quantity=p_counted_quantity-system_quantity_snapshot,line_status='COUNTED',
  counted_by=v_user,counted_at=now(),count_notes=nullif(btrim(p_notes),'')
 where cycle_count_line_id=p_cycle_count_line_id;
end;$function$;

create or replace function public.submit_inventory_cycle_count(p_cycle_count_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid();v_cc inventory.cycle_counts%rowtype;v_line record;v_current numeric;v_request uuid;v_submitted integer:=0;v_matched integer:=0;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('inventory.cycle_counts.create',null) or not public.has_permission('inventory.stock.adjust',null) then raise exception 'Cycle-count submit and adjustment-request permissions are required' using errcode='42501'; end if;
 select * into v_cc from inventory.cycle_counts where cycle_count_id=p_cycle_count_id for update;
 if not found or v_cc.count_status<>'IN_PROGRESS' then raise exception 'Cycle count is not open'; end if;
 if exists(select 1 from inventory.cycle_count_lines where cycle_count_id=p_cycle_count_id and counted_quantity is null) then raise exception 'Every cycle-count line must be counted before submission'; end if;
 for v_line in select cl.*,s.on_hand_quantity current_quantity from inventory.cycle_count_lines cl join inventory.stock_scopes s on s.stock_scope_id=cl.stock_scope_id where cl.cycle_count_id=p_cycle_count_id order by cl.stock_scope_id for update of s,cl
 loop
  v_current:=v_line.current_quantity;
  if v_current<>v_line.system_quantity_snapshot then raise exception 'Stock changed after count start for stock scope %. Recount is required.',v_line.stock_scope_id; end if;
  if v_line.counted_quantity=v_line.system_quantity_snapshot then
   update inventory.cycle_count_lines set line_status='MATCHED',variance_quantity=0 where cycle_count_line_id=v_line.cycle_count_line_id;
   v_matched:=v_matched+1;
  else
   v_request:=public.create_inventory_adjustment_request(
    v_line.stock_scope_id,null,
    case when v_line.counted_quantity>v_line.system_quantity_snapshot then 'INCREASE' else 'DECREASE' end,
    abs(v_line.counted_quantity-v_line.system_quantity_snapshot),
    'CYCLE_COUNT_VARIANCE',
    'Cycle count '||v_cc.count_number||': physical count variance. '||coalesce(v_line.count_notes,'No additional notes.'),
    gen_random_uuid()
   );
   update inventory.cycle_count_lines set line_status='ADJUSTMENT_REQUESTED',adjustment_request_id=v_request where cycle_count_line_id=v_line.cycle_count_line_id;
   v_submitted:=v_submitted+1;
  end if;
 end loop;
 update inventory.cycle_counts set count_status='SUBMITTED',submitted_by=v_user,submitted_at=now() where cycle_count_id=p_cycle_count_id;
 return jsonb_build_object('cycle_count_id',p_cycle_count_id,'status','SUBMITTED','adjustment_requests_created',v_submitted,'matched_lines',v_matched,'stock_changed',false);
end;$function$;

revoke all on function public.list_inventory_cycle_count_candidates(uuid) from public,anon;
revoke all on function public.create_inventory_cycle_count(uuid,uuid[],text) from public,anon;
revoke all on function public.list_inventory_cycle_counts() from public,anon;
revoke all on function public.record_inventory_cycle_count_line(uuid,numeric,text) from public,anon;
revoke all on function public.submit_inventory_cycle_count(uuid) from public,anon;
grant execute on function public.list_inventory_cycle_count_candidates(uuid) to authenticated;
grant execute on function public.create_inventory_cycle_count(uuid,uuid[],text) to authenticated;
grant execute on function public.list_inventory_cycle_counts() to authenticated;
grant execute on function public.record_inventory_cycle_count_line(uuid,numeric,text) to authenticated;
grant execute on function public.submit_inventory_cycle_count(uuid) to authenticated;
comment on function public.submit_inventory_cycle_count(uuid) is 'Submits physical count variances as independent stock adjustment requests; it never changes inventory balances.';
commit;