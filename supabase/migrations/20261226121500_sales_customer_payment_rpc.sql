-- Secure browser entry point for recording customer receipts.
-- Actor identity is always derived from the authenticated JWT; callers cannot spoof it.
create or replace function public.record_customer_payment(
  p_receipt_number character varying,
  p_idempotency_key uuid,
  p_organisation_id uuid,
  p_currency_code character varying,
  p_payment_amount numeric,
  p_payment_method character varying,
  p_payment_reference character varying,
  p_payment_date date,
  p_notes text default null
)
returns uuid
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

  if not public.has_permission('sales.payments.record', null) then
    raise exception 'You do not have permission to record customer payments' using errcode = '42501';
  end if;

  return sales.record_customer_payment(
    p_receipt_number,
    p_idempotency_key,
    p_organisation_id,
    p_currency_code,
    p_payment_amount,
    p_payment_method,
    p_payment_reference,
    p_payment_date,
    v_actor_id,
    p_notes
  );
end;
$function$;

revoke all on function public.record_customer_payment(character varying, uuid, uuid, character varying, numeric, character varying, character varying, date, text) from public, anon;
grant execute on function public.record_customer_payment(character varying, uuid, uuid, character varying, numeric, character varying, character varying, date, text) to authenticated;
comment on function public.record_customer_payment(character varying, uuid, uuid, character varying, numeric, character varying, character varying, date, text)
  is 'Records a customer receipt through the sales subledger using the authenticated actor and sales.payments.record permission.';
