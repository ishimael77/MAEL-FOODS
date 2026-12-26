begin;

-- The Finance UI must receive the active approval request identity and state.
-- Without these fields, approvers cannot submit a decision against the request.
create or replace function public.list_supplier_payments_workspace()
returns jsonb language plpgsql stable security definer set search_path=''
as $f$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('finance.supplier_payments.read',null) then raise exception 'Supplier payment read permission required' using errcode='42501'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object(
  'supplier_payment_id',p.supplier_payment_id,
  'payment_number',p.payment_number,
  'supplier_organisation_id',p.supplier_organisation_id,
  'supplier_name',coalesce(o.trading_name,o.legal_name),
  'currency_code',p.currency_code,
  'payment_amount',p.payment_amount,
  'payment_method',p.payment_method,
  'payment_reference',p.payment_reference,
  'payment_date',p.payment_date,
  'payment_status',p.payment_status,
  'payment_purpose',p.payment_purpose,
  'requested_by',p.requested_by,
  'approved_by',p.approved_by,
  'paid_by',p.paid_by,
  'notes',p.notes,
  'approval_request_id',ar.approval_request_id,
  'approval_request_status',ar.request_status,
  'approval_current_step',ar.current_step,
  'allocated_amount',coalesce((select sum(a.allocated_amount)
    from finance.supplier_payment_allocations a
    where a.supplier_payment_id=p.supplier_payment_id and a.allocation_status='ACTIVE'),0)
 ) order by p.created_at desc)
 from finance.supplier_payments p
 join org.organisations o on o.organisation_id=p.supplier_organisation_id
 left join governance.approval_requests ar
  on ar.transaction_type='SUPPLIER_PAYMENT' and ar.transaction_id=p.supplier_payment_id
 ),'[]'::jsonb);
end;$f$;

revoke all on function public.list_supplier_payments_workspace() from public,anon;
grant execute on function public.list_supplier_payments_workspace() to authenticated;

commit;