begin;
create or replace function public.list_supplier_bill_candidates()
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_result jsonb;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.supplier_bills.create',null) then raise exception 'You do not have permission to prepare supplier bills' using errcode='42501'; end if;
 select jsonb_build_object('orders',coalesce((
  select jsonb_agg(jsonb_build_object(
   'purchase_order_id',po.purchase_order_id,'purchase_order_number',po.purchase_order_number,
   'supplier_organisation_id',po.supplier_organisation_id,'supplier_name',coalesce(o.trading_name,o.legal_name),
   'currency_code',po.currency_code,
   'lines',coalesce((select jsonb_agg(jsonb_build_object(
    'goods_receipt_line_id',grl.goods_receipt_line_id,'goods_receipt_id',gr.goods_receipt_id,
    'goods_receipt_number',gr.goods_receipt_number,'purchase_order_line_id',pol.purchase_order_line_id,
    'line_number',pol.line_number,'description_snapshot',pol.description_snapshot,
    'accepted_quantity',a.accepted_quantity,'already_billed_quantity',coalesce(b.billed_quantity,0),
    'remaining_quantity',greatest(a.accepted_quantity-coalesce(b.billed_quantity,0),0),
    'unit_price',pol.unit_price,'unit_id',pol.unit_id
   ) order by gr.received_at,gr.goods_receipt_number,grl.line_number)
   from procurement.goods_receipt_lines grl
   join procurement.goods_receipts gr on gr.goods_receipt_id=grl.goods_receipt_id
   join procurement.purchase_order_lines pol on pol.purchase_order_line_id=grl.purchase_order_line_id
   join lateral (select coalesce(sum(d.disposition_quantity),0) accepted_quantity
    from procurement.quality_inspection_lines il
    join procurement.quality_inspections qi on qi.quality_inspection_id=il.quality_inspection_id
    join procurement.quality_dispositions d on d.inspection_line_id=il.inspection_line_id
    where il.goods_receipt_line_id=grl.goods_receipt_line_id and qi.review_status='APPROVED'
     and d.disposition_type='ACCEPT' and d.disposition_status in ('AUTHORISED','APPLIED')) a on true
   left join lateral (select coalesce(sum(bl.billed_quantity),0) billed_quantity
    from procurement.supplier_bill_lines bl join procurement.supplier_bills sb on sb.supplier_bill_id=bl.supplier_bill_id
    where bl.goods_receipt_line_id=grl.goods_receipt_line_id and sb.bill_status not in ('DRAFT','VOID')) b on true
   where gr.purchase_order_id=po.purchase_order_id
    and gr.receipt_status in ('ACCEPTED','PARTIALLY_ACCEPTED','PARTIALLY_REJECTED')
    and a.accepted_quantity>coalesce(b.billed_quantity,0)
   ),'[]'::jsonb)
  ) order by po.order_date desc)
  from procurement.purchase_orders po join org.organisations o on o.organisation_id=po.supplier_organisation_id
  where exists(select 1 from procurement.goods_receipts gr where gr.purchase_order_id=po.purchase_order_id and gr.receipt_status in ('ACCEPTED','PARTIALLY_ACCEPTED','PARTIALLY_REJECTED'))
 ),'[]'::jsonb)) into v_result;
 return v_result;
end;$function$;
revoke all on function public.list_supplier_bill_candidates() from public,anon;
grant execute on function public.list_supplier_bill_candidates() to authenticated;
comment on function public.list_supplier_bill_candidates() is 'Lists only authorised accepted receipt quantities still available to be billed.';
commit;