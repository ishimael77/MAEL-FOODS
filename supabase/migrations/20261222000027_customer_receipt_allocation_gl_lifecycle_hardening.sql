-- MAEL FOODS Migration 0027: Customer Receipt / Allocation GL Lifecycle Hardening
-- Extends the canonical journal builder to accept allocation events introduced
-- in migration 0026. Keeps balanced-draft, mapping, fiscal-period, fingerprint
-- and idempotency controls.
create or replace function finance.build_subledger_journal_draft(
 p_ledger_book_id uuid,p_source_type varchar,p_source_id uuid,p_event_code varchar,
 p_journal_number varchar,p_journal_date date,p_description text,p_currency_code varchar,
 p_exchange_rate numeric,p_lines jsonb,p_idempotency_key uuid,p_actor_id uuid
) returns uuid language plpgsql security definer set search_path=''
as $$
declare
 v_book finance.ledger_books%rowtype; v_period finance.fiscal_periods%rowtype;
 v_journal_id uuid; v_existing finance.subledger_journal_build_requests%rowtype;
 v_line jsonb; v_role varchar(48); v_account_id uuid;
 v_debit numeric(20,4); v_credit numeric(20,4);
 v_functional_debit numeric(20,4); v_functional_credit numeric(20,4);
 v_total_debit numeric(20,4):=0; v_total_credit numeric(20,4):=0;
 v_line_no integer:=0; v_fingerprint text;
begin
 if p_ledger_book_id is null or p_source_id is null or p_idempotency_key is null
 or p_actor_id is null or p_journal_date is null or p_exchange_rate is null
 or p_exchange_rate<=0 or nullif(btrim(p_journal_number),'') is null
 or nullif(btrim(p_description),'') is null or p_lines is null
 or jsonb_typeof(p_lines)<>'array' or jsonb_array_length(p_lines)<2 then
  raise exception 'Complete journal header, actor, idempotency key and at least two lines are required'; end if;
 if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
 if not ((p_source_type='CUSTOMER_INVOICE' and p_event_code='INVOICE_ISSUED')
  or (p_source_type='CUSTOMER_PAYMENT' and p_event_code='PAYMENT_RECEIVED')
  or (p_source_type='CUSTOMER_PAYMENT_ALLOCATION' and p_event_code in ('ALLOCATION_POSTED','ALLOCATION_REVERSED'))
  or (p_source_type='SUPPLIER_BILL' and p_event_code='BILL_APPROVED')
  or (p_source_type='SUPPLIER_PAYMENT' and p_event_code='PAYMENT_PAID')
  or (p_source_type='INVENTORY_MOVEMENT' and p_event_code='MOVEMENT_POSTED')) then
  raise exception 'Unsupported subledger source/event combination'; end if;
 if not exists(select 1 from core.currencies where currency_code=p_currency_code) then raise exception 'Unknown transaction currency'; end if;
 v_fingerprint:=md5(concat_ws('|',p_ledger_book_id::text,p_source_type,p_source_id::text,
  p_event_code,p_journal_number,p_journal_date::text,p_description,p_currency_code,p_exchange_rate::text,p_lines::text));
 select * into v_existing from finance.subledger_journal_build_requests where idempotency_key=p_idempotency_key for update;
 if found then
  if v_existing.request_fingerprint<>v_fingerprint then raise exception 'Idempotency key reused with different journal build data'; end if;
  return v_existing.journal_id;
 end if;
 select * into v_existing from finance.subledger_journal_build_requests
 where ledger_book_id=p_ledger_book_id and source_type=p_source_type and source_id=p_source_id and event_code=p_event_code for update;
 if found then raise exception 'This source event already has a journal build request under another idempotency key'; end if;
 perform 1 from finance.ledger_books where ledger_book_id=p_ledger_book_id and book_status='ACTIVE' for update;
 if not found then raise exception 'Active ledger book required'; end if;
 select * into v_book from finance.ledger_books where ledger_book_id=p_ledger_book_id;
 if p_currency_code=v_book.functional_currency_code and p_exchange_rate<>1 then raise exception 'Functional-currency journals must use exchange rate 1'; end if;
 select * into v_period from finance.fiscal_periods where ledger_book_id=p_ledger_book_id
 and p_journal_date between start_date and end_date and period_status='OPEN' for update;
 if not found then raise exception 'An OPEN fiscal period covering the journal date is required'; end if;
 for v_line in select value from jsonb_array_elements(p_lines) loop
  v_role:=v_line->>'account_role_code';
  if v_role is null or nullif(btrim(v_line->>'description'),'') is null then raise exception 'Each line requires account_role_code and description'; end if;
  if (v_line ? 'debit')=(v_line ? 'credit') then raise exception 'Each line must contain exactly one of debit or credit'; end if;
  v_debit:=coalesce((v_line->>'debit')::numeric,0); v_credit:=coalesce((v_line->>'credit')::numeric,0);
  if v_debit<0 or v_credit<0 or (v_debit=0 and v_credit=0) or (v_debit>0 and v_credit>0) then raise exception 'Journal line amounts must be positive on exactly one side'; end if;
  perform finance.get_mapped_account(p_ledger_book_id,v_role,p_journal_date);
  v_functional_debit:=round(v_debit*p_exchange_rate,4); v_functional_credit:=round(v_credit*p_exchange_rate,4);
  v_total_debit:=v_total_debit+v_functional_debit; v_total_credit:=v_total_credit+v_functional_credit; v_line_no:=v_line_no+1;
 end loop;
 if v_total_debit=0 or v_total_debit<>v_total_credit then raise exception 'Journal is not balanced in functional currency: debit %, credit %',v_total_debit,v_total_credit; end if;
 insert into finance.journal_entries(ledger_book_id,fiscal_period_id,journal_number,journal_date,
  journal_description,journal_source,external_reference,journal_status,created_by)
 values(p_ledger_book_id,v_period.fiscal_period_id,p_journal_number,p_journal_date,
  p_description,'SYSTEM_ADJUSTMENT',p_source_type||':'||p_source_id::text,'DRAFT',p_actor_id)
 returning journal_id into v_journal_id;
 v_line_no:=0;
 for v_line in select value from jsonb_array_elements(p_lines) loop
  v_role:=v_line->>'account_role_code'; v_debit:=coalesce((v_line->>'debit')::numeric,0); v_credit:=coalesce((v_line->>'credit')::numeric,0);
  v_account_id:=finance.get_mapped_account(p_ledger_book_id,v_role,p_journal_date); v_line_no:=v_line_no+1;
  insert into finance.journal_lines(journal_id,ledger_book_id,line_number,account_id,line_description,
   debit_amount,credit_amount,original_currency_code,original_debit_amount,original_credit_amount,exchange_rate)
  values(v_journal_id,p_ledger_book_id,v_line_no,v_account_id,v_line->>'description',
   round(v_debit*p_exchange_rate,4),round(v_credit*p_exchange_rate,4),p_currency_code,v_debit,v_credit,p_exchange_rate);
 end loop;
 insert into finance.subledger_journal_build_requests(idempotency_key,ledger_book_id,source_type,source_id,event_code,journal_id,request_fingerprint,requested_by)
 values(p_idempotency_key,p_ledger_book_id,p_source_type,p_source_id,p_event_code,v_journal_id,v_fingerprint,p_actor_id)
 returning * into v_existing;
 insert into finance.subledger_journal_build_events(build_request_id,event_type,event_data,actor_id)
 values(v_existing.build_request_id,'DRAFT_BUILT',jsonb_build_object('journal_id',v_journal_id,
  'source_type',p_source_type,'source_id',p_source_id,'event_code',p_event_code,'line_count',v_line_no,
  'functional_debit',v_total_debit,'functional_credit',v_total_credit),p_actor_id);
 return v_journal_id;
end $$;
revoke all on function finance.build_subledger_journal_draft(uuid,character varying,uuid,character varying,character varying,date,text,character varying,numeric,jsonb,uuid,uuid) from public,anon,authenticated;
grant execute on function finance.build_subledger_journal_draft(uuid,character varying,uuid,character varying,character varying,date,text,character varying,numeric,jsonb,uuid,uuid) to service_role;
comment on constraint subledger_build_source_event_check on finance.subledger_journal_build_requests is
'Permitted subledger source/event pairs, including customer payment allocation and its reversal.';