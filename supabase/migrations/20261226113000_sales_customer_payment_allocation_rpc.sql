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
