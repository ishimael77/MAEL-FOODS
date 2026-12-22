-- MAEL FOODS Migration 0022: Configurable, effective-dated account mappings

create table finance.account_mapping_roles (
 account_role_code varchar(48) primary key,
 account_role_name varchar(120) not null,
 expected_account_type varchar(16) not null check(expected_account_type in ('ASSET','LIABILITY','EQUITY','REVENUE','EXPENSE')),
 role_description text not null,
 is_active boolean not null default true,
 created_at timestamptz not null default now()
);

insert into finance.account_mapping_roles(account_role_code,account_role_name,expected_account_type,role_description) values
 ('TRADE_RECEIVABLES','Trade receivables','ASSET','Customer invoice balances due from customers.'),
 ('CUSTOMER_RECEIPT_CLEARING','Customer receipt clearing','ASSET','Receipts awaiting allocation or bank settlement/reconciliation.'),
 ('SALES_REVENUE','Sales revenue','REVENUE','Revenue recognised from accepted customer sales.'),
 ('SALES_DISCOUNTS','Sales discounts','REVENUE','Contra-revenue for approved sales discounts.'),
 ('OUTPUT_TAX_PAYABLE','Output tax payable','LIABILITY','Tax collected on taxable sales, where applicable.'),
 ('TRADE_PAYABLES','Trade payables','LIABILITY','Approved supplier bills due to suppliers.'),
 ('SUPPLIER_PAYMENT_CLEARING','Supplier payment clearing','ASSET','Supplier payments awaiting bank/cash reconciliation.'),
 ('SUPPLIER_ADVANCES','Supplier advances','ASSET','Payments made to suppliers before bill settlement.'),
 ('INVENTORY','Inventory','ASSET','Carrying value of saleable inventory.'),
 ('COST_OF_GOODS_SOLD','Cost of goods sold','EXPENSE','Cost recognised when inventory is sold.'),
 ('GOODS_RECEIVED_NOT_INVOICED','Goods received not invoiced','LIABILITY','Accrual for received goods not yet matched to supplier bills.'),
 ('INPUT_TAX_RECOVERABLE','Input tax recoverable','ASSET','Recoverable input tax, subject to tax eligibility.'),
 ('INVENTORY_VARIANCE','Inventory variance','EXPENSE','Approved stock count and valuation differences.'),
 ('INVENTORY_WRITE_OFF','Inventory write-off','EXPENSE','Approved inventory losses and write-offs.'),
 ('FREIGHT_IN','Freight-in and landed costs','ASSET','Capitalisable freight and landed costs before allocation.'),
 ('FOREIGN_EXCHANGE_GAIN','Foreign exchange gain','REVENUE','Realised or recognised FX gains.'),
 ('FOREIGN_EXCHANGE_LOSS','Foreign exchange loss','EXPENSE','Realised or recognised FX losses.'),
 ('ROUNDING_DIFFERENCE','Rounding difference','EXPENSE','Approved immaterial rounding differences.')
on conflict(account_role_code) do nothing;

create table finance.account_mapping_rules (
 account_mapping_rule_id uuid primary key default gen_random_uuid(),
 ledger_book_id uuid not null references finance.ledger_books(ledger_book_id) on delete restrict,
 account_role_code varchar(48) not null references finance.account_mapping_roles(account_role_code) on delete restrict,
 account_id uuid not null references finance.chart_of_accounts(account_id) on delete restrict,
 effective_from date not null,
 effective_to date,
 mapping_status varchar(16) not null default 'DRAFT' check(mapping_status in ('DRAFT','APPROVED')),
 created_by uuid not null references identity.profiles(user_id) on delete restrict,
 created_at timestamptz not null default now(),
 approved_by uuid references identity.profiles(user_id) on delete restrict,
 approved_at timestamptz,
 check(effective_to is null or effective_to>=effective_from),
 check((mapping_status='DRAFT' and approved_by is null and approved_at is null)
    or (mapping_status='APPROVED' and approved_by is not null and approved_at is not null))
);

create index account_mapping_lookup_idx on finance.account_mapping_rules
 (ledger_book_id,account_role_code,effective_from,effective_to) where mapping_status='APPROVED';

create table finance.account_mapping_events (
 account_mapping_event_id uuid primary key default gen_random_uuid(),
 account_mapping_rule_id uuid not null references finance.account_mapping_rules(account_mapping_rule_id) on delete restrict,
 event_type varchar(24) not null check(event_type in ('CREATED','APPROVED')),
 event_data jsonb not null default '{}'::jsonb,
 actor_id uuid not null references identity.profiles(user_id) on delete restrict,
 occurred_at timestamptz not null default now()
);

create or replace function finance.validate_account_mapping_draft()
returns trigger language plpgsql set search_path=''
as $$
declare v_expected varchar(16);
begin
 if tg_op='INSERT' then
  if new.mapping_status<>'DRAFT' or new.approved_by is not null or new.approved_at is not null then
   raise exception 'New account mappings must start as drafts';
  end if;
 elsif old.mapping_status<>'DRAFT' then
  raise exception 'Approved account mappings are immutable';
 elsif new.mapping_status='APPROVED' then
  if (new.ledger_book_id,new.account_role_code,new.account_id,new.effective_from,new.effective_to,new.created_by,new.created_at)
    is distinct from
     (old.ledger_book_id,old.account_role_code,old.account_id,old.effective_from,old.effective_to,old.created_by,old.created_at)
   or new.approved_by is null or new.approved_at is null then
   raise exception 'Approval may only change mapping status and approval metadata';
  end if;
 elsif new.mapping_status='DRAFT' then
  if new.approved_by is not null or new.approved_at is not null then
   raise exception 'Draft mapping cannot contain approval metadata';
  end if;
 else
  raise exception 'Invalid account mapping status transition';
 end if;
 select expected_account_type into v_expected from finance.account_mapping_roles
  where account_role_code=new.account_role_code and is_active=true;
 if not found then raise exception 'Active account mapping role is required'; end if;
 if not exists(select 1 from finance.chart_of_accounts a
  where a.account_id=new.account_id and a.ledger_book_id=new.ledger_book_id
   and a.account_type=v_expected and a.account_status='ACTIVE'
   and a.allow_posting=true and a.is_control_account=false) then
  raise exception 'Mapped account must be active, postable, non-control and match the role account type in this ledger book';
 end if;
 if tg_op='INSERT' or new.mapping_status='DRAFT' then
  new.approved_by:=null; new.approved_at:=null;
 end if;
 return new;
end $$;

create trigger account_mapping_draft_guard
before insert or update on finance.account_mapping_rules
for each row execute function finance.validate_account_mapping_draft();

create or replace function finance.audit_account_mapping_creation()
returns trigger language plpgsql set search_path=''
as $$
begin
 insert into finance.account_mapping_events(account_mapping_rule_id,event_type,event_data,actor_id)
 values(new.account_mapping_rule_id,'CREATED',jsonb_build_object('ledger_book_id',new.ledger_book_id,
  'account_role_code',new.account_role_code,'account_id',new.account_id,
  'effective_from',new.effective_from,'effective_to',new.effective_to),new.created_by);
 return new;
end $$;
create trigger account_mapping_creation_audit
after insert on finance.account_mapping_rules
for each row execute function finance.audit_account_mapping_creation();

create or replace function finance.approve_account_mapping(
 p_account_mapping_rule_id uuid,p_actor_id uuid
) returns void language plpgsql security definer set search_path=''
as $$
declare r finance.account_mapping_rules%rowtype; v_expected varchar(16);
begin
 if p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id) then
  raise exception 'Valid actor required';
 end if;
 select * into r from finance.account_mapping_rules
  where account_mapping_rule_id=p_account_mapping_rule_id for update;
 if not found or r.mapping_status<>'DRAFT' then raise exception 'Only draft account mappings can be approved'; end if;
 if r.created_by=p_actor_id then raise exception 'Mapping creator cannot approve the same mapping'; end if;
 perform 1 from finance.ledger_books where ledger_book_id=r.ledger_book_id and book_status='ACTIVE' for update;
 if not found then raise exception 'Active ledger book required'; end if;
 select expected_account_type into v_expected from finance.account_mapping_roles
  where account_role_code=r.account_role_code and is_active=true;
 if not found or not exists(select 1 from finance.chart_of_accounts a
  where a.account_id=r.account_id and a.ledger_book_id=r.ledger_book_id
   and a.account_type=v_expected and a.account_status='ACTIVE'
   and a.allow_posting=true and a.is_control_account=false) then
  raise exception 'Mapped account is no longer eligible';
 end if;
 if exists(select 1 from finance.account_mapping_rules x
  where x.ledger_book_id=r.ledger_book_id and x.account_role_code=r.account_role_code
   and x.mapping_status='APPROVED'
   and daterange(x.effective_from,case when x.effective_to is null then null else x.effective_to+1 end,'[)')
       && daterange(r.effective_from,case when r.effective_to is null then null else r.effective_to+1 end,'[)')) then
  raise exception 'An approved mapping already covers part of this effective date range';
 end if;
 update finance.account_mapping_rules set mapping_status='APPROVED',approved_by=p_actor_id,approved_at=now()
  where account_mapping_rule_id=r.account_mapping_rule_id;
 insert into finance.account_mapping_events(account_mapping_rule_id,event_type,event_data,actor_id)
 values(r.account_mapping_rule_id,'APPROVED',jsonb_build_object('ledger_book_id',r.ledger_book_id,
  'account_role_code',r.account_role_code,'account_id',r.account_id,
  'effective_from',r.effective_from,'effective_to',r.effective_to),p_actor_id);
end $$;

create or replace function finance.get_mapped_account(
 p_ledger_book_id uuid,p_account_role_code varchar,p_effective_date date
) returns uuid language plpgsql stable security definer set search_path=''
as $$
declare v_account_id uuid;
begin
 select account_id into v_account_id from finance.account_mapping_rules
 where ledger_book_id=p_ledger_book_id and account_role_code=p_account_role_code
  and mapping_status='APPROVED' and effective_from<=p_effective_date
  and (effective_to is null or effective_to>=p_effective_date);
 if not found then raise exception 'No approved account mapping for role % on date %',p_account_role_code,p_effective_date; end if;
 return v_account_id;
end $$;

alter table finance.account_mapping_roles enable row level security;
alter table finance.account_mapping_rules enable row level security;
alter table finance.account_mapping_events enable row level security;
revoke all on finance.account_mapping_roles,finance.account_mapping_rules,finance.account_mapping_events from public,anon,authenticated;
grant select on finance.account_mapping_roles,finance.account_mapping_rules,finance.account_mapping_events to service_role;
grant insert,update,delete on finance.account_mapping_rules to service_role;
grant insert on finance.account_mapping_events to service_role;
revoke all on function finance.approve_account_mapping(uuid,uuid) from public,anon,authenticated;
grant execute on function finance.approve_account_mapping(uuid,uuid) to service_role;
revoke all on function finance.get_mapped_account(uuid,character varying,date) from public,anon,authenticated;
grant execute on function finance.get_mapped_account(uuid,character varying,date) to service_role;
