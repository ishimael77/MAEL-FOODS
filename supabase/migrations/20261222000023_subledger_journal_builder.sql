-- MAEL FOODS Migration 0023: Controlled Subledger Journal Builder
-- Builds balanced draft journals from approved account roles. Submission, maker-checker
-- approval, posting and source linking remain separate controlled steps.
create table finance.subledger_journal_build_requests (
 build_request_id uuid primary key default gen_random_uuid(),
 idempotency_key uuid not null unique,
 ledger_book_id uuid not null references finance.ledger_books(ledger_book_id) on delete restrict,
 source_type varchar(32) not null, source_id uuid not null, event_code varchar(32) not null,
 journal_id uuid references finance.journal_entries(journal_id) on delete restrict,
 request_fingerprint text not null,
 requested_by uuid not null references identity.profiles(user_id) on delete restrict,
 created_at timestamptz not null default now(),
 constraint subledger_build_source_event_check check (
 (source_type='CUSTOMER_INVOICE' and event_code='INVOICE_ISSUED') or
 (source_type='CUSTOMER_PAYMENT' and event_code='PAYMENT_RECEIVED') or
 (source_type='SUPPLIER_BILL' and event_code='BILL_APPROVED') or
 (source_type='SUPPLIER_PAYMENT' and event_code='PAYMENT_PAID') or
 (source_type='INVENTORY_MOVEMENT' and event_code='MOVEMENT_POSTED')),
 constraint subledger_build_source_unique unique(ledger_book_id,source_type,source_id,event_code)
);
create table finance.subledger_journal_build_events (
 build_event_id uuid primary key default gen_random_uuid(),
 build_request_id uuid not null references finance.subledger_journal_build_requests(build_request_id) on delete restrict,
 event_type varchar(24) not null check(event_type='DRAFT_BUILT'),
 event_data jsonb not null default '{}'::jsonb,
 actor_id uuid not null references identity.profiles(user_id) on delete restrict,
 occurred_at timestamptz not null default now()
);
create or replace function finance.build_subledger_journal_draft(
 p_ledger_book_id uuid,p_source_type varchar,p_source_id uuid,p_event_code varchar,
 p_journal_number varchar,p_journal_date date,p_description text,p_currency_code varchar,
 p_exchange_rate numeric,p_lines jsonb,p_idempotency_key uuid,p_actor_id uuid
) returns uuid language plpgsql security definer set search_path=''
as $$
declare
 b finance.ledger_books%rowtype; fp finance.fiscal_periods%rowtype;
 existing finance.subledger_journal_build_requests%rowtype;
 jid uuid; line jsonb; role varchar(48); aid uuid;
 dr numeric(20,4); cr numeric(20,4); total_dr numeric(20,4):=0; total_cr numeric(20,4):=0;
 functional_dr numeric(20,4); functional_cr numeric(20,4); n integer:=0;
 fingerprint text; req_id uuid;
begin
 if p_ledger_book_id is null or p_source_id is null or p_idempotency_key is null or p_actor_id is null
 or p_journal_date is null or p_exchange_rate is null or p_exchange_rate<=0
 or nullif(btrim(p_journal_number),'') is null or nullif(btrim(p_description),'') is null
 or p_lines is null or jsonb_typeof(p_lines)<>'array' or jsonb_array_length(p_lines)<2 then
 raise exception 'Complete journal header, actor, idempotency key and at least two lines are required'; end if;
 if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
 if not ((p_source_type='CUSTOMER_INVOICE' and p_event_code='INVOICE_ISSUED') or
 (p_source_type='CUSTOMER_PAYMENT' and p_event_code='PAYMENT_RECEIVED') or
 (p_source_type='SUPPLIER_BILL' and p_event_code='BILL_APPROVED') or
 (p_source_type='SUPPLIER_PAYMENT' and p_event_code='PAYMENT_PAID') or
 (p_source_type='INVENTORY_MOVEMENT' and p_event_code='MOVEMENT_POSTED')) then
 raise exception 'Unsupported subledger source/event combination'; end if;
 if not exists(select 1 from core.currencies where currency_code=p_currency_code) then raise exception 'Unknown transaction currency'; end if;
 fingerprint:=md5(concat_ws('|',p_ledger_book_id::text,p_source_type,p_source_id::text,p_event_code,
 p_journal_number,p_journal_date::text,p_description,p_currency_code,p_exchange_rate::text,p_lines::text));
 select * into existing from finance.subledger_journal_build_requests where idempotency_key=p_idempotency_key for update;
 if found then
  if existing.request_fingerprint<>fingerprint then raise exception 'Idempotency key reused with different journal build data'; end if;
  return existing.journal_id;
 end if;
 select * into b from finance.ledger_books where ledger_book_id=p_ledger_book_id and book_status='ACTIVE' for update;
 if not found then raise exception 'Active ledger book required'; end if;
 if p_currency_code=b.functional_currency_code and p_exchange_rate<>1 then raise exception 'Functional-currency journals must use exchange rate 1'; end if;
 select * into fp from finance.fiscal_periods where ledger_book_id=p_ledger_book_id
 and p_journal_date between start_date and end_date and period_status='OPEN' for update;
 if not found then raise exception 'OPEN fiscal period covering journal date required'; end if;
 for line in select value from jsonb_array_elements(p_lines) loop
  role:=line->>'account_role_code';
  if role is null or nullif(btrim(line->>'description'),'') is null then raise exception 'Each line requires account role and description'; end if;
  if (line?'debit')=(line?'credit') then raise exception 'Each line must contain exactly one debit or credit'; end if;
  dr:=coalesce((line->>'debit')::numeric,0); cr:=coalesce((line->>'credit')::numeric,0);
  if dr<0 or cr<0 or (dr=0 and cr=0) or (dr>0 and cr>0) then raise exception 'Line amount must be positive on exactly one side'; end if;
  aid:=finance.get_mapped_account(p_ledger_book_id,role,p_journal_date);
  functional_dr:=round(dr*p_exchange_rate,4); functional_cr:=round(cr*p_exchange_rate,4);
  total_dr:=total_dr+functional_dr; total_cr:=total_cr+functional_cr; n:=n+1;
 end loop;
 if total_dr=0 or total_dr<>total_cr then raise exception 'Journal unbalanced in functional currency: debit %, credit %',total_dr,total_cr; end if;
 insert into finance.journal_entries(ledger_book_id,fiscal_period_id,journal_number,journal_date,
 journal_description,journal_source,external_reference,journal_status,created_by)
 values(p_ledger_book_id,fp.fiscal_period_id,p_journal_number,p_journal_date,p_description,
 'SYSTEM_ADJUSTMENT',p_source_type||':'||p_source_id::text,'DRAFT',p_actor_id) returning journal_id into jid;
 n:=0;
 for line in select value from jsonb_array_elements(p_lines) loop
  role:=line->>'account_role_code'; dr:=coalesce((line->>'debit')::numeric,0); cr:=coalesce((line->>'credit')::numeric,0);
  aid:=finance.get_mapped_account(p_ledger_book_id,role,p_journal_date); n:=n+1;
  insert into finance.journal_lines(journal_id,ledger_book_id,line_number,account_id,line_description,
  debit_amount,credit_amount,original_currency_code,original_debit_amount,original_credit_amount,exchange_rate)
  values(jid,p_ledger_book_id,n,aid,line->>'description',round(dr*p_exchange_rate,4),
  round(cr*p_exchange_rate,4),p_currency_code,dr,cr,p_exchange_rate);
 end loop;
 insert into finance.subledger_journal_build_requests(idempotency_key,ledger_book_id,source_type,
 source_id,event_code,journal_id,request_fingerprint,requested_by)
 values(p_idempotency_key,p_ledger_book_id,p_source_type,p_source_id,p_event_code,jid,fingerprint,p_actor_id)
 returning build_request_id into req_id;
 insert into finance.subledger_journal_build_events(build_request_id,event_type,event_data,actor_id)
 values(req_id,'DRAFT_BUILT',jsonb_build_object('journal_id',jid,'source_type',p_source_type,
 'source_id',p_source_id,'event_code',p_event_code,'line_count',n,
 'functional_debit',total_dr,'functional_credit',total_cr),p_actor_id);
 return jid;
end $$;
alter table finance.subledger_journal_build_requests enable row level security;
alter table finance.subledger_journal_build_events enable row level security;
revoke all on finance.subledger_journal_build_requests,finance.subledger_journal_build_events from public,anon,authenticated;
grant select,insert on finance.subledger_journal_build_requests,finance.subledger_journal_build_events to service_role;
revoke all on function finance.build_subledger_journal_draft(uuid,character varying,uuid,character varying,character varying,date,text,character varying,numeric,jsonb,uuid,uuid) from public,anon,authenticated;
grant execute on function finance.build_subledger_journal_draft(uuid,character varying,uuid,character varying,character varying,date,text,character varying,numeric,jsonb,uuid,uuid) to service_role;