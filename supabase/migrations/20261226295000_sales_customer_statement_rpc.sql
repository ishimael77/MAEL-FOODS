begin;
create or replace function public.get_customer_statement(p_customer_organisation_id uuid,p_currency_code varchar,p_from_date date,p_to_date date)
returns jsonb language plpgsql stable security definer set search_path=''
as $f$
declare v_customer text;v_opening numeric;v_debits numeric;v_credits numeric;v_closing numeric;v_transactions jsonb;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('sales.invoices.read',null) or not public.has_permission('sales.payments.read',null) then raise exception 'Customer statement requires invoice and payment read permissions' using errcode='42501'; end if;
 if p_customer_organisation_id is null or p_currency_code is null or p_from_date is null or p_to_date is null or p_to_date<p_from_date then raise exception 'Customer, currency and a valid statement date range are required'; end if;
 select coalesce(o.trading_name,o.legal_name) into v_customer from org.organisations o
 join org.organisation_roles r on r.organisation_id=o.organisation_id and r.role_code='CUSTOMER' and r.role_status='ACTIVE'
 where o.organisation_id=p_customer_organisation_id and o.organisation_status='ACTIVE';
 if v_customer is null then raise exception 'Active customer organisation not found'; end if;
 with transactions as (
  select i.invoice_date transaction_date,i.invoice_number reference_number,'INVOICE'::text transaction_type,
   i.grand_total debit_amount,0::numeric credit_amount,i.due_date detail
  from sales.customer_invoices i where i.organisation_id=p_customer_organisation_id and i.currency_code=p_currency_code
   and i.invoice_status='ISSUED' and i.voided_at is null
  union all
  select p.payment_date,p.receipt_number,'RECEIPT',0::numeric,p.payment_amount,null::date
  from sales.customer_payments p where p.organisation_id=p_customer_organisation_id and p.currency_code=p_currency_code
   and p.voided_at is null and p.payment_status not in ('VOIDED','REVERSED')
  union all
  select c.credit_note_date,c.credit_note_number,'CREDIT_NOTE',0::numeric,c.grand_total,null::date
  from sales.customer_credit_notes c where c.organisation_id=p_customer_organisation_id and c.currency_code=p_currency_code
   and c.credit_note_status='ISSUED' and c.voided_at is null
 ), opening as (
  select coalesce(sum(debit_amount-credit_amount),0)::numeric opening_balance from transactions where transaction_date<p_from_date
 ), period as (
  select * from transactions where transaction_date between p_from_date and p_to_date
 ), totals as (
  select coalesce(sum(debit_amount),0)::numeric debits,coalesce(sum(credit_amount),0)::numeric credits from period
 ), running as (
  select p.*,o.opening_balance+sum(p.debit_amount-p.credit_amount) over(order by p.transaction_date,p.transaction_type,p.reference_number rows unbounded preceding) running_balance
  from period p cross join opening o
 )
 select (select opening_balance from opening),(select debits from totals),(select credits from totals),
  (select opening_balance+debits-credits from opening cross join totals),
  coalesce((select jsonb_agg(jsonb_build_object('transaction_date',transaction_date,'reference_number',reference_number,'transaction_type',transaction_type,'debit_amount',debit_amount,'credit_amount',credit_amount,'running_balance',running_balance,'detail',detail) order by transaction_date,transaction_type,reference_number) from running),'[]'::jsonb)
 into v_opening,v_debits,v_credits,v_closing,v_transactions;
 return jsonb_build_object('customer_organisation_id',p_customer_organisation_id,'customer_name',v_customer,'currency_code',p_currency_code,
  'from_date',p_from_date,'to_date',p_to_date,'opening_balance',v_opening,'total_debits',v_debits,'total_credits',v_credits,'closing_balance',v_closing,'transactions',v_transactions);
end;$f$;
revoke all on function public.get_customer_statement(uuid,varchar,date,date) from public,anon;
grant execute on function public.get_customer_statement(uuid,varchar,date,date) to authenticated;
comment on function public.get_customer_statement(uuid,varchar,date,date) is 'Returns a customer account statement with opening balance, invoices, receipts, credit notes and running balance.';
commit;