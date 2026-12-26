begin;
create or replace function public.list_supplier_bills_workspace()
returns jsonb language plpgsql stable security definer set search_path=''
as $f$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.supplier_bills.read',null) then raise exception 'Supplier bill read permission required' using errcode='42501'; end if;
 return jsonb_build_object('bills',coalesce((
  select jsonb_agg(jsonb_build_object(
   'supplier_bill_id',b.supplier_bill_id,'supplier_bill_number',b.supplier_bill_number,
   'supplier_invoice_number',b.supplier_invoice_number,'supplier_name',coalesce(o.trading_name,o.legal_name),
   'purchase_order_number',po.purchase_order_number,'currency_code',b.currency_code,
   'invoice_date',b.invoice_date,'due_date',b.due_date,'bill_status',b.bill_status,'bill_total',b.bill_total,
   'approval_request_id',ar.approval_request_id,'approval_request_status',ar.request_status,
   'approval_current_step',ar.current_step,
   'holds',coalesce((select jsonb_agg(jsonb_build_object(
    'supplier_bill_hold_id',h.supplier_bill_hold_id,'hold_amount',h.hold_amount,
    'currency_code',h.currency_code,'hold_status',h.hold_status,'hold_reason',h.hold_reason
   ) order by h.created_at desc) from procurement.supplier_bill_holds h
     where h.supplier_bill_id=b.supplier_bill_id),'[]'::jsonb)
  ) order by b.created_at desc)
  from procurement.supplier_bills b
  join org.organisations o on o.organisation_id=b.supplier_organisation_id
  join procurement.purchase_orders po on po.purchase_order_id=b.purchase_order_id
  left join governance.approval_requests ar
   on ar.transaction_type='SUPPLIER_BILL' and ar.transaction_id=b.supplier_bill_id
 ),'[]'::jsonb));
end;$f$;
revoke all on function public.list_supplier_bills_workspace() from public,anon;
grant execute on function public.list_supplier_bills_workspace() to authenticated;
commit;
