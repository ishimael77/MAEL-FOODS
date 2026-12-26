begin;
create or replace function public.submit_supplier_bill(p_supplier_bill_id uuid)
returns void language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid();v_line record;v_accepted numeric(20,6);v_billed numeric(20,6);
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.supplier_bills.submit',null) then raise exception 'You do not have permission to submit supplier bills' using errcode='42501'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_supplier_bill_id::text,0));
 if not exists(select 1 from procurement.supplier_bills b where b.supplier_bill_id=p_supplier_bill_id and b.bill_status='DRAFT' and b.created_by<>v_user) then
  raise exception 'Only another officer may submit a draft supplier bill for independent approval';
 end if;
 for v_line in
  select l.goods_receipt_line_id,l.billed_quantity
  from procurement.supplier_bill_lines l
  where l.supplier_bill_id=p_supplier_bill_id
 loop
  select coalesce(sum(d.disposition_quantity),0) into v_accepted
  from procurement.quality_inspection_lines il
  join procurement.quality_inspections qi on qi.quality_inspection_id=il.quality_inspection_id
  join procurement.quality_dispositions d on d.inspection_line_id=il.inspection_line_id
  where il.goods_receipt_line_id=v_line.goods_receipt_line_id
   and qi.review_status='APPROVED'
   and d.disposition_type='ACCEPT' and d.disposition_status in ('AUTHORISED','APPLIED');
  select coalesce(sum(l.billed_quantity),0) into v_billed
  from procurement.supplier_bill_lines l
  join procurement.supplier_bills b on b.supplier_bill_id=l.supplier_bill_id
  where l.goods_receipt_line_id=v_line.goods_receipt_line_id
   and (b.bill_status not in ('DRAFT','VOID') or b.supplier_bill_id=p_supplier_bill_id);
  if v_billed>v_accepted then
   raise exception 'Cumulative bill quantity exceeds the independently accepted quantity on goods receipt line %',v_line.goods_receipt_line_id;
  end if;
 end loop;
 perform procurement.submit_supplier_bill(p_supplier_bill_id,v_user);
end;$function$;
revoke all on function public.submit_supplier_bill(uuid) from public,anon;
grant execute on function public.submit_supplier_bill(uuid) to authenticated;
comment on function public.submit_supplier_bill(uuid) is 'Submits a supplier bill only after per-receipt-line accepted quantity checks and underlying PO price/quantity controls; requires a different officer from the draft creator.';
commit;