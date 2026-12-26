begin;

-- Manual journals are prepared as drafts. Existing submit/approve/post RPCs
-- remain the only route to the general ledger.
create or replace function public.list_finance_manual_journal_reference_data()
returns jsonb
language plpgsql
stable
security definer
set search_path=''
as $function$
declare v_org uuid; v_result jsonb;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('finance.journals.create',null) then
  raise exception 'Manual journal preparation permission required' using errcode='42501';
 end if;
 select organisation_id into v_org from org.organisations
 where organisation_code='MAEL-HQ' and organisation_status='ACTIVE' limit 1;
 if v_org is null then raise exception 'MAEL-HQ organisation is not active'; end if;
 select jsonb_build_object(
  'ledger_books',coalesce((select jsonb_agg(jsonb_build_object(
    'ledger_book_id',b.ledger_book_id,'book_code',b.book_code,'book_name',b.book_name,
    'functional_currency_code',b.functional_currency_code)
    order by b.is_primary desc,b.book_code)
    from finance.ledger_books b where b.organisation_id=v_org and b.book_status='ACTIVE'),'[]'::jsonb),
  'periods',coalesce((select jsonb_agg(jsonb_build_object(
    'fiscal_period_id',p.fiscal_period_id,'ledger_book_id',p.ledger_book_id,
    'period_code',p.period_code,'period_name',p.period_name,
    'start_date',p.start_date,'end_date',p.end_date)
    order by p.start_date desc)
    from finance.fiscal_periods p join finance.ledger_books b using(ledger_book_id)
    where b.organisation_id=v_org and b.book_status='ACTIVE' and p.period_status='OPEN'),'[]'::jsonb),
  'accounts',coalesce((select jsonb_agg(jsonb_build_object(
    'account_id',a.account_id,'ledger_book_id',a.ledger_book_id,
    'account_code',a.account_code,'account_name',a.account_name,
    'account_type',a.account_type)
    order by a.account_code)
    from finance.chart_of_accounts a join finance.ledger_books b using(ledger_book_id)
    where b.organisation_id=v_org and b.book_status='ACTIVE'
      and a.account_status='ACTIVE' and a.allow_posting and not a.is_control_account),'[]'::jsonb),
  'currencies',coalesce((select jsonb_agg(jsonb_build_object(
    'currency_code',c.currency_code,'currency_name',c.currency_name)
    order by c.currency_code) from core.currencies c where c.is_active),'[]'::jsonb)
 ) into v_result;
 return v_result;
end;
$function$;

create or replace function public.create_manual_journal_draft(
 p_journal_number varchar,
 p_journal_date date,
 p_journal_description text,
 p_external_reference varchar,
 p_lines jsonb
) returns uuid
language plpgsql
security definer
set search_path=''
as $function$
declare
 v_actor uuid:=auth.uid();
 v_org uuid;
 v_book finance.ledger_books%rowtype;
 v_period finance.fiscal_periods%rowtype;
 v_journal_id uuid;
 v_line jsonb;
 v_account_id uuid;
 v_currency varchar(3);
 v_debit numeric(20,4);
 v_credit numeric(20,4);
 v_rate numeric(20,10);
 v_functional_debit numeric(20,4);
 v_functional_credit numeric(20,4);
 v_total_debit numeric(20,4):=0;
 v_total_credit numeric(20,4):=0;
 v_line_number integer:=0;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('finance.journals.create',null) then
  raise exception 'Manual journal preparation permission required' using errcode='42501';
 end if;
 if nullif(btrim(p_journal_number),'') is null or p_journal_date is null
  or nullif(btrim(p_journal_description),'') is null then
  raise exception 'Journal number, date and description are required';
 end if;
 if p_lines is null or jsonb_typeof(p_lines)<>'array' or jsonb_array_length(p_lines)<2 then
  raise exception 'At least two journal lines are required';
 end if;
 if jsonb_array_length(p_lines)>200 then raise exception 'A journal cannot exceed 200 lines'; end if;

 select organisation_id into v_org from org.organisations
 where organisation_code='MAEL-HQ' and organisation_status='ACTIVE' limit 1;
 if v_org is null then raise exception 'MAEL-HQ organisation is not active'; end if;
 select * into v_book from finance.ledger_books
 where organisation_id=v_org and book_status='ACTIVE'
 order by is_primary desc,created_at asc limit 1;
 if not found then raise exception 'An active MAEL-HQ ledger book is required'; end if;
 select * into v_period from finance.fiscal_periods
 where ledger_book_id=v_book.ledger_book_id and period_status='OPEN'
  and p_journal_date between start_date and end_date for update;
 if not found then raise exception 'Journal date must fall within an open fiscal period'; end if;
 if exists(select 1 from finance.journal_entries
  where ledger_book_id=v_book.ledger_book_id and journal_number=btrim(p_journal_number)) then
  raise exception 'Journal number already exists in this ledger book';
 end if;

 insert into finance.journal_entries(
  ledger_book_id,fiscal_period_id,journal_number,journal_date,journal_description,
  journal_source,external_reference,created_by
 ) values (
  v_book.ledger_book_id,v_period.fiscal_period_id,btrim(p_journal_number),
  p_journal_date,btrim(p_journal_description),'MANUAL',nullif(btrim(p_external_reference),''),v_actor
 ) returning journal_id into v_journal_id;

 for v_line in select value from jsonb_array_elements(p_lines)
 loop
  v_line_number:=v_line_number+1;
  v_account_id:=nullif(v_line->>'account_id','')::uuid;
  v_currency:=upper(btrim(coalesce(v_line->>'currency_code',v_book.functional_currency_code)));
  v_debit:=coalesce(nullif(v_line->>'debit_amount','')::numeric,0);
  v_credit:=coalesce(nullif(v_line->>'credit_amount','')::numeric,0);
  v_rate:=coalesce(nullif(v_line->>'exchange_rate','')::numeric,1);
  if v_account_id is null or v_currency is null or v_rate<=0
   or v_debit<0 or v_credit<0 or ((v_debit>0)=(v_credit>0)) then
   raise exception 'Each line requires a posting account, currency, positive exchange rate and exactly one positive debit or credit';
  end if;
  if not exists(select 1 from finance.chart_of_accounts a
   where a.account_id=v_account_id and a.ledger_book_id=v_book.ledger_book_id
    and a.account_status='ACTIVE' and a.allow_posting and not a.is_control_account) then
   raise exception 'Journal line contains an inactive, control or non-posting account';
  end if;
  if not exists(select 1 from core.currencies c where c.currency_code=v_currency and c.is_active) then
   raise exception 'Journal line currency is not active';
  end if;
  if v_currency=v_book.functional_currency_code and v_rate<>1 then
   raise exception 'Functional-currency lines must use an exchange rate of 1';
  end if;
  v_functional_debit:=round(v_debit*v_rate,4);
  v_functional_credit:=round(v_credit*v_rate,4);
  v_total_debit:=v_total_debit+v_functional_debit;
  v_total_credit:=v_total_credit+v_functional_credit;
  insert into finance.journal_lines(
   journal_id,ledger_book_id,line_number,account_id,line_description,
   debit_amount,credit_amount,original_currency_code,
   original_debit_amount,original_credit_amount,exchange_rate
  ) values(
   v_journal_id,v_book.ledger_book_id,v_line_number,v_account_id,
   nullif(btrim(v_line->>'line_description'),''),
   v_functional_debit,v_functional_credit,v_currency,
   v_debit,v_credit,v_rate
  );
 end loop;
 if v_total_debit<=0 or v_total_debit<>v_total_credit then
  raise exception 'Journal must balance in functional currency; debits % do not equal credits %',
   v_total_debit,v_total_credit;
 end if;
 insert into finance.journal_events(journal_id,event_type,event_data,actor_id)
 values(v_journal_id,'MANUAL_DRAFT_CREATED',jsonb_build_object(
  'journal_number',btrim(p_journal_number),'line_count',v_line_number,
  'functional_debits',v_total_debit,'functional_credits',v_total_credit,
  'functional_currency',v_book.functional_currency_code),v_actor);
 return v_journal_id;
end;
$function$;

revoke all on function public.list_finance_manual_journal_reference_data() from public,anon;
revoke all on function public.create_manual_journal_draft(varchar,date,text,varchar,jsonb) from public,anon;
grant execute on function public.list_finance_manual_journal_reference_data() to authenticated;
grant execute on function public.create_manual_journal_draft(varchar,date,text,varchar,jsonb) to authenticated;

commit;
