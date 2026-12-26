begin;
alter table finance.supplier_payments
 add column if not exists settlement_reference varchar(160);

create or replace function public.execute_supplier_payment(
 p_supplier_payment_id uuid,p_settlement_reference text
)
returns void language plpgsql security definer set search_path=''
as $f$
declare v_payment finance.supplier_payments%rowtype;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('finance.supplier_payments.execute',null) then raise exception 'Supplier payment execute permission required' using errcode='42501'; end if;
 if p_settlement_reference is null or length(btrim(p_settlement_reference))<5 then
  raise exception 'A bank, cash receipt or mobile-money settlement reference of at least five characters is required';
 end if;
 select * into v_payment from finance.supplier_payments
 where supplier_payment_id=p_supplier_payment_id for update;
 if not found then raise exception 'Supplier payment not found'; end if;
 if v_payment.payment_status='PAID' then
  if v_payment.settlement_reference=btrim(p_settlement_reference) then return; end if;
  raise exception 'Payment is already marked paid with a different settlement reference';
 end if;
 if v_payment.payment_status<>'APPROVED' then raise exception 'Only approved supplier payments can be executed'; end if;
 if v_payment.approved_by=auth.uid() then raise exception 'Payment approver cannot execute the payment' using errcode='42501'; end if;
 update finance.supplier_payments set settlement_reference=btrim(p_settlement_reference)
 where supplier_payment_id=p_supplier_payment_id;
 perform finance.mark_supplier_payment_paid(p_supplier_payment_id,auth.uid());
 insert into finance.supplier_payment_events(supplier_payment_id,event_type,event_data,actor_id)
 values(p_supplier_payment_id,'SETTLEMENT_REFERENCE_CAPTURED',
  jsonb_build_object('settlement_reference',btrim(p_settlement_reference)),auth.uid());
end;$f$;

-- Disable the old reference-free execution endpoint to prevent bypass.
create or replace function public.mark_supplier_payment_paid(p_supplier_payment_id uuid)
returns void language plpgsql security definer set search_path=''
as $f$
begin
 raise exception 'Use execute_supplier_payment and provide the actual settlement reference';
end;$f$;

create or replace function public.list_supplier_payments_workspace()
returns jsonb language plpgsql stable security definer set search_path=''
as $f$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('finance.supplier_payments.read',null) then raise exception 'Supplier payment read permission required' using errcode='42501'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object(
  'supplier_payment_id',p.supplier_payment_id,'payment_number',p.payment_number,
  'supplier_organisation_id',p.supplier_organisation_id,'supplier_name',coalesce(o.trading_name,o.legal_name),
  'currency_code',p.currency_code,'payment_amount',p.payment_amount,'payment_method',p.payment_method,
  'payment_reference',p.payment_reference,'settlement_reference',p.settlement_reference,
  'payment_date',p.payment_date,'payment_status',p.payment_status,
  'payment_purpose',p.payment_purpose,'requested_by',p.requested_by,'approved_by',p.approved_by,
  'paid_by',p.paid_by,'paid_at',p.paid_at,'notes',p.notes,
  'allocated_amount',coalesce((select sum(a.allocated_amount) from finance.supplier_payment_allocations a
    where a.supplier_payment_id=p.supplier_payment_id and a.allocation_status='ACTIVE'),0),
  'approval_request_id',ar.approval_request_id,'approval_request_status',ar.request_status,
  'approval_current_step',ar.current_step
 ) order by p.created_at desc) from finance.supplier_payments p
 join org.organisations o on o.organisation_id=p.supplier_organisation_id
 left join governance.approval_requests ar on ar.transaction_type='SUPPLIER_PAYMENT' and ar.transaction_id=p.supplier_payment_id
 ),'[]'::jsonb);
end;$f$;

revoke all on function public.execute_supplier_payment(uuid,text) from public,anon;
revoke all on function public.mark_supplier_payment_paid(uuid) from public,anon;
revoke all on function public.list_supplier_payments_workspace() from public,anon;
grant execute on function public.execute_supplier_payment(uuid,text) to authenticated;
grant execute on function public.mark_supplier_payment_paid(uuid) to authenticated;
grant execute on function public.list_supplier_payments_workspace() to authenticated;
commit;
