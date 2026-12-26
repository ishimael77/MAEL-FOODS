begin;

-- Finance Manager may initiate a reversal request. Approval and posting
-- remain separate permissions held by distinct roles.
insert into identity.role_permissions(role_id,permission_id)
select r.role_id,p.permission_id
from identity.roles r
join identity.permissions p on p.permission_code='finance.journals.reverse' and p.is_active
where r.role_code='FINANCE_MANAGER' and r.is_active
on conflict do nothing;

create or replace function public.list_finance_journal_detail(p_journal_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $f$
declare v_result jsonb;v_org uuid;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not (public.has_permission('finance.journals.read',null)
   or public.has_permission('finance.journals.approve',null)
   or public.has_permission('finance.journals.post',null)) then
  raise exception 'Journal read or approval permission required' using errcode='42501';
 end if;
 select organisation_id into v_org from org.organisations where organisation_code='MAEL-HQ' limit 1;
 select jsonb_build_object(
  'journal_id',j.journal_id,'journal_number',j.journal_number,'journal_date',j.journal_date,
  'journal_description',j.journal_description,'journal_source',j.journal_source,
  'external_reference',j.external_reference,'journal_status',j.journal_status,
  'ledger_book_id',j.ledger_book_id,'book_code',b.book_code,'book_name',b.book_name,
  'functional_currency_code',b.functional_currency_code,'period_code',p.period_code,
  'period_start',p.start_date,'period_end',p.end_date,'created_by',j.created_by,
  'submitted_by',j.submitted_by,'approved_by',j.approved_by,'posted_by',j.posted_by,
  'lines',coalesce((
   select jsonb_agg(jsonb_build_object(
    'journal_line_id',l.journal_line_id,'line_number',l.line_number,
    'account_id',l.account_id,'account_code',a.account_code,'account_name',a.account_name,
    'line_description',l.line_description,'debit_amount',l.debit_amount,
    'credit_amount',l.credit_amount,'original_currency_code',l.original_currency_code,
    'original_debit_amount',l.original_debit_amount,'original_credit_amount',l.original_credit_amount,
    'exchange_rate',l.exchange_rate
   ) order by l.line_number)
   from finance.journal_lines l join finance.chart_of_accounts a on a.account_id=l.account_id
   where l.journal_id=j.journal_id
  ),'[]'::jsonb),
  'events',coalesce((
   select jsonb_agg(jsonb_build_object('event_type',e.event_type,'event_data',e.event_data,'actor_id',e.actor_id,'occurred_at',e.occurred_at) order by e.occurred_at)
   from finance.journal_events e where e.journal_id=j.journal_id
  ),'[]'::jsonb)
 ) into v_result
 from finance.journal_entries j
 join finance.ledger_books b on b.ledger_book_id=j.ledger_book_id and b.organisation_id=v_org
 join finance.fiscal_periods p on p.fiscal_period_id=j.fiscal_period_id
 where j.journal_id=p_journal_id;
 if v_result is null then raise exception 'Journal not found in MAEL-HQ ledger scope'; end if;
 return v_result;
end;$f$;

create or replace function public.submit_journal(p_journal_id uuid)
returns void language plpgsql security definer set search_path=''
as $f$
declare v_org uuid;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('finance.journals.create',null) then raise exception 'Journal preparation permission required' using errcode='42501'; end if;
 select organisation_id into v_org from org.organisations where organisation_code='MAEL-HQ' limit 1;
 if not exists(select 1 from finance.journal_entries j join finance.ledger_books b on b.ledger_book_id=j.ledger_book_id
  where j.journal_id=p_journal_id and b.organisation_id=v_org) then raise exception 'Journal not found in MAEL-HQ ledger scope'; end if;
 perform finance.submit_journal(p_journal_id,auth.uid());
end;$f$;

create or replace function public.approve_journal(p_journal_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $f$
declare v_org uuid;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('finance.journals.approve',null) then raise exception 'Journal approval permission required' using errcode='42501'; end if;
 if nullif(btrim(p_reason),'') is null or length(btrim(p_reason))<5 then raise exception 'An approval reason of at least five characters is required'; end if;
 select organisation_id into v_org from org.organisations where organisation_code='MAEL-HQ' limit 1;
 if not exists(select 1 from finance.journal_entries j join finance.ledger_books b on b.ledger_book_id=j.ledger_book_id
  where j.journal_id=p_journal_id and b.organisation_id=v_org) then raise exception 'Journal not found in MAEL-HQ ledger scope'; end if;
 perform finance.approve_journal(p_journal_id,auth.uid());
 insert into finance.journal_events(journal_id,event_type,event_data,actor_id)
 values(p_journal_id,'APPROVAL_REASON_RECORDED',jsonb_build_object('reason',btrim(p_reason)),auth.uid());
end;$f$;

create or replace function public.post_journal(p_journal_id uuid,p_idempotency_key uuid)
returns void language plpgsql security definer set search_path=''
as $f$
declare v_org uuid;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('finance.journals.post',null) then raise exception 'Journal posting permission required' using errcode='42501'; end if;
 if p_idempotency_key is null then raise exception 'Posting idempotency key is required'; end if;
 select organisation_id into v_org from org.organisations where organisation_code='MAEL-HQ' limit 1;
 if not exists(select 1 from finance.journal_entries j join finance.ledger_books b on b.ledger_book_id=j.ledger_book_id
  where j.journal_id=p_journal_id and b.organisation_id=v_org) then raise exception 'Journal not found in MAEL-HQ ledger scope'; end if;
 perform finance.post_journal(p_journal_id,p_idempotency_key,auth.uid());
end;$f$;

create or replace function public.create_journal_reversal(
 p_original_journal_id uuid,p_reversal_number varchar,p_reversal_date date,p_reason text
)
returns uuid language plpgsql security definer set search_path=''
as $f$
declare v_org uuid;v_reversal uuid;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('finance.journals.reverse',null) then raise exception 'Journal reversal permission required' using errcode='42501'; end if;
 if nullif(btrim(p_reversal_number),'') is null or p_reversal_date is null or length(btrim(p_reason))<5 then
  raise exception 'Reversal number, date and reason are required';
 end if;
 select organisation_id into v_org from org.organisations where organisation_code='MAEL-HQ' limit 1;
 if not exists(select 1 from finance.journal_entries j join finance.ledger_books b on b.ledger_book_id=j.ledger_book_id
  where j.journal_id=p_original_journal_id and b.organisation_id=v_org and j.journal_status='POSTED') then
  raise exception 'Only a posted journal in MAEL-HQ can be reversed';
 end if;
 v_reversal:=finance.create_journal_reversal(p_original_journal_id,btrim(p_reversal_number),p_reversal_date,auth.uid(),btrim(p_reason));
 return v_reversal;
end;$f$;

revoke all on function public.list_finance_journal_detail(uuid) from public,anon;
revoke all on function public.submit_journal(uuid) from public,anon;
revoke all on function public.approve_journal(uuid,text) from public,anon;
revoke all on function public.post_journal(uuid,uuid) from public,anon;
revoke all on function public.create_journal_reversal(uuid,varchar,date,text) from public,anon;
grant execute on function public.list_finance_journal_detail(uuid) to authenticated;
grant execute on function public.submit_journal(uuid) to authenticated;
grant execute on function public.approve_journal(uuid,text) to authenticated;
grant execute on function public.post_journal(uuid,uuid) to authenticated;
grant execute on function public.create_journal_reversal(uuid,varchar,date,text) to authenticated;

commit;
