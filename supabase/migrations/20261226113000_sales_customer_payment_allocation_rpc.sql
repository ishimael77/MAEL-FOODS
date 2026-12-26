-- Expose the existing customer receipt allocation domain operation safely to authenticated clients.
-- The actor is always derived from the verified Supabase session.
create or replace function public.allocate_customer_payment(
  p_customer_payment_id uuid,
  p_customer_invoice_id uuid,
  p_amount numeric
) returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor_id uuid := auth.uid();
begin
  if v_actor_id is null then
    raise exception 'Authentication is required' using errcode = '42501';
  end if;
  if not public.has_permission('sales.payments.allocate', null) then
    raise exception 'You do not have permission to allocate customer receipts' using errcode = '42501';
  end if;
  if p_amount is null or p_amount <= 0 then
    raise exception 'Allocation amount must be positive';
  end if;
  return sales.allocate_customer_payment(
    p_customer_payment_id,
    p_customer_invoice_id,
    p_amount,
    v_actor_id
  );
end;
$function$;

revoke all on function public.allocate_customer_payment(uuid, uuid, numeric) from public;
revoke all on function public.allocate_customer_payment(uuid, uuid, numeric) from anon;
grant execute on function public.allocate_customer_payment(uuid, uuid, numeric) to authenticated;


-- Return only open invoices belonging to the selected receipt's customer and currency.
create or replace function public.list_customer_payment_allocation_invoices(
  p_customer_payment_id uuid
) returns table (
  customer_invoice_id uuid,
  invoice_number varchar,
  currency_code varchar,
  outstanding_amount numeric
)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor_id uuid := auth.uid();
  v_payment sales.customer_payments%rowtype;
begin
  if v_actor_id is null then
    raise exception 'Authentication is required' using errcode = '42501';
  end if;
  if not public.has_permission('sales.payments.read', null)
     or not public.has_permission('sales.payments.allocate', null) then
    raise exception 'You do not have permission to view receipt allocation candidates' using errcode = '42501';
  end if;

  select * into v_payment
  from sales.customer_payments
  where customer_payment_id = p_customer_payment_id
  for share;

  if not found or v_payment.payment_status <> 'RECEIVED' or v_payment.voided_at is not null then
    raise exception 'An active received customer payment is required';
  end if;

  return query
  select b.customer_invoice_id, b.invoice_number, b.currency_code, b.outstanding_amount
  from sales.customer_invoice_balances b
  join sales.customer_invoices i using (customer_invoice_id)
  where b.organisation_id = v_payment.organisation_id
    and b.currency_code = v_payment.currency_code
    and i.invoice_status = 'ISSUED'
    and i.voided_at is null
    and b.outstanding_amount > 0
  order by i.invoice_date, i.created_at, i.customer_invoice_id;
end;
$function$;

revoke all on function public.list_customer_payment_allocation_invoices(uuid) from public;
revoke all on function public.list_customer_payment_allocation_invoices(uuid) from anon;
grant execute on function public.list_customer_payment_allocation_invoices(uuid) to authenticated;
