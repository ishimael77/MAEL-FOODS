-- Secure browser entry points for customer invoicing from accepted deliveries.
-- Business rules and posting remain in the existing sales subledger function.
-- The actor is always derived from the authenticated JWT.
create or replace function public.list_customer_invoice_delivery_candidates()
returns table (
  delivery_line_result_id uuid,
  delivery_number varchar,
  delivery_status varchar,
  delivery_date timestamptz,
  sales_order_id uuid,
  sales_order_number varchar,
  customer_name text,
  currency_code varchar,
  sales_order_line_id uuid,
  description_snapshot text,
  accepted_quantity numeric,
  already_invoiced_quantity numeric,
  uninvoiced_quantity numeric
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null then
    raise exception 'Authentication is required' using errcode = '42501';
  end if;

  if not public.has_permission('sales.invoices.read', null)
     or not public.has_permission('sales.invoices.create', null) then
    raise exception 'You do not have permission to view invoice-eligible delivery quantities' using errcode = '42501';
  end if;

  return query
  select
    dlr.delivery_line_result_id,
    dr.delivery_number,
    dr.delivery_status,
    coalesce(dr.delivered_at, dr.attempted_at) as delivery_date,
    so.sales_order_id,
    so.sales_order_number,
    coalesce(o.trading_name, o.legal_name)::text as customer_name,
    so.currency_code,
    sol.sales_order_line_id,
    sol.description_snapshot,
    dlr.accepted_quantity,
    coalesce(inv.invoiced_quantity, 0)::numeric as already_invoiced_quantity,
    (dlr.accepted_quantity - coalesce(inv.invoiced_quantity, 0))::numeric as uninvoiced_quantity
  from logistics.delivery_line_results dlr
  join logistics.delivery_records dr
    on dr.delivery_record_id = dlr.delivery_record_id
  join logistics.dispatch_lines dpl
    on dpl.dispatch_line_id = dlr.dispatch_line_id
  join logistics.dispatches dp
    on dp.dispatch_id = dpl.dispatch_id
  join sales.sales_orders so
    on so.sales_order_id = dp.sales_order_id
  join sales.sales_order_lines sol
    on sol.sales_order_line_id = dpl.sales_order_line_id
  join org.organisations o
    on o.organisation_id = so.organisation_id
  left join lateral (
    select sum(cild.invoiced_quantity) as invoiced_quantity
    from sales.customer_invoice_line_deliveries cild
    where cild.delivery_line_result_id = dlr.delivery_line_result_id
  ) inv on true
  where dr.delivery_status in ('DELIVERED', 'PARTIALLY_DELIVERED')
    and dlr.accepted_quantity > coalesce(inv.invoiced_quantity, 0)
  order by coalesce(dr.delivered_at, dr.attempted_at), so.sales_order_number, sol.line_no;
end;
$function$;

create or replace function public.create_customer_invoice_from_accepted_deliveries(
  p_invoice_number varchar,
  p_idempotency_key uuid,
  p_delivery_line_result_ids uuid[],
  p_due_date date default null,
  p_invoice_date date default current_date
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

  if not public.has_permission('sales.invoices.create', null) then
    raise exception 'You do not have permission to create customer invoices' using errcode = '42501';
  end if;

  return sales.create_customer_invoice_from_accepted_deliveries(
    p_invoice_number,
    p_idempotency_key,
    p_delivery_line_result_ids,
    v_actor_id,
    p_due_date,
    p_invoice_date
  );
end;
$function$;

revoke all on function public.list_customer_invoice_delivery_candidates() from public, anon;
revoke all on function public.create_customer_invoice_from_accepted_deliveries(varchar, uuid, uuid[], date, date) from public, anon;
grant execute on function public.list_customer_invoice_delivery_candidates() to authenticated;
grant execute on function public.create_customer_invoice_from_accepted_deliveries(varchar, uuid, uuid[], date, date) to authenticated;

comment on function public.list_customer_invoice_delivery_candidates()
  is 'Lists accepted, delivered quantities not yet invoiced; requires sales.invoices.read and sales.invoices.create.';
comment on function public.create_customer_invoice_from_accepted_deliveries(varchar, uuid, uuid[], date, date)
  is 'Issues a customer invoice only for accepted delivery quantities, using the authenticated actor and sales.invoices.create permission.';
