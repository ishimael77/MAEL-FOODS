begin;
insert into identity.permissions(permission_code,permission_name,domain_code,resource_code,action_code,permission_description,is_sensitive)
values
('procurement.supplier_bills.read','View supplier bills','PROCUREMENT','SUPPLIER_BILLS','READ','View supplier bills, approvals, holds and balances.',false),
('procurement.supplier_bills.create','Create supplier bill drafts','PROCUREMENT','SUPPLIER_BILLS','CREATE','Create supplier bill drafts against accepted goods receipt quantities.',true),
('procurement.supplier_bills.submit','Submit supplier bills for approval','PROCUREMENT','SUPPLIER_BILLS','SUBMIT','Submit supplier bills for independent approval.',true),
('procurement.supplier_bills.approve','Approve supplier bills','PROCUREMENT','SUPPLIER_BILLS','APPROVE','Independently approve supplier bills after receipt and quantity checks.',true),
('procurement.supplier_bills.hold','Place supplier bill holds','PROCUREMENT','SUPPLIER_BILLS','HOLD','Place documented supplier bill holds.',true),
('procurement.supplier_bills.hold.release','Release supplier bill holds','PROCUREMENT','SUPPLIER_BILLS','HOLD_RELEASE','Release documented supplier bill holds.',true)
on conflict(permission_code) do update set permission_name=excluded.permission_name,permission_description=excluded.permission_description,is_active=true,is_sensitive=excluded.is_sensitive;

create or replace function public.list_goods_receipt_candidates()
returns jsonb language plpgsql stable security definer set search_path=''
as $f$
declare v_data jsonb;
begin
 if auth.uid() is null or not public.has_permission('procurement.receipts.record',null) then raise exception 'Goods receipt record permission required' using errcode='42501'; end if;
 v_data:=public.list_receiving_workspace();
 if v_data is null then raise exception 'Receiving workspace is not available'; end if;
 return jsonb_build_object('orders',v_data->'purchase_orders','lines',v_data->'purchase_order_lines','warehouses',v_data->'warehouses','locations',v_data->'storage_locations');
end;$f$;

create or replace function public.list_supplier_bill_candidates()
returns jsonb language plpgsql stable security definer set search_path=''
as $f$
begin
 if auth.uid() is null or not public.has_permission('procurement.supplier_bills.create',null) then raise exception 'Supplier bill create permission required' using errcode='42501'; end if;
 return jsonb_build_object('orders',coalesce((
  select jsonb_agg(jsonb_build_object('purchase_order_id',po.purchase_order_id,'purchase_order_number',po.purchase_order_number,
   'supplier_organisation_id',po.supplier_organisation_id,'supplier_name',coalesce(o.trading_name,o.legal_name),
   'currency_code',po.currency_code,'lines',coalesce((
    select jsonb_agg(jsonb_build_object('purchase_order_line_id',pol.purchase_order_line_id,
     'product_id',pol.product_id,'product_name',p.product_name,'description_snapshot',pol.description_snapshot,
     'unit_id',pol.unit_id,'unit_name',u.unit_name,'unit_price',pol.unit_price,
     'goods_receipt_line_id',grl.goods_receipt_line_id,'goods_receipt_number',gr.goods_receipt_number,
     'accepted_quantity',accepted.accepted_quantity,'already_billed_quantity',billed.billed_quantity,
     'remaining_quantity',greatest(accepted.accepted_quantity-billed.billed_quantity,0)
    ) order by gr.received_at,gr.goods_receipt_number,grl.line_number)
    from procurement.goods_receipt_lines grl
    join procurement.goods_receipts gr on gr.goods_receipt_id=grl.goods_receipt_id and gr.receipt_status<>'CANCELLED'
    join procurement.purchase_order_lines pol on pol.purchase_order_line_id=grl.purchase_order_line_id
    join catalog.products p on p.product_id=pol.product_id
    join core.measurement_units u on u.unit_id=pol.unit_id
    cross join lateral(select coalesce(sum(d.accepted_quantity),0)::numeric accepted_quantity
      from procurement.quality_dispositions d
      where d.goods_receipt_line_id=grl.goods_receipt_line_id and d.disposition_status='APPLIED'
       and d.disposition_code in ('ACCEPT','CONDITIONAL_ACCEPT')) accepted
    cross join lateral(select coalesce(sum(bl.billed_quantity),0)::numeric billed_quantity
      from procurement.supplier_bill_lines bl join procurement.supplier_bills sb on sb.supplier_bill_id=bl.supplier_bill_id
      where bl.goods_receipt_line_id=grl.goods_receipt_line_id and sb.bill_status<>'VOID') billed
    where gr.purchase_order_id=po.purchase_order_id and accepted.accepted_quantity>billed.billed_quantity
   ),'[]'::jsonb)
  ) order by po.order_date desc,po.purchase_order_number)
  from procurement.purchase_orders po join org.organisations o on o.organisation_id=po.supplier_organisation_id
  where po.order_status in ('APPROVED','ISSUED','PARTIALLY_RECEIVED','RECEIVED')
  and exists(select 1 from procurement.goods_receipts gr join procurement.goods_receipt_lines grl on grl.goods_receipt_id=gr.goods_receipt_id
   where gr.purchase_order_id=po.purchase_order_id and gr.receipt_status<>'CANCELLED')
 ),'[]'::jsonb));
end;$f$;

create or replace function public.create_supplier_bill_draft(
 p_purchase_order_id uuid,p_supplier_invoice_number varchar,p_invoice_date date,p_due_date date,p_lines jsonb
)
returns uuid language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_po procurement.purchase_orders%rowtype;v_id uuid:=gen_random_uuid();v_number varchar(48);
 v_line jsonb;v_line_no integer:=0;v_pol procurement.purchase_order_lines%rowtype;v_grl procurement.goods_receipt_lines%rowtype;
 v_accepted numeric;v_billed numeric;v_qty numeric;v_price numeric;v_discount numeric;v_tax numeric;v_freight numeric;v_total numeric;
 v_subtotal numeric:=0;v_discount_total numeric:=0;v_tax_total numeric:=0;v_freight_total numeric:=0;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.supplier_bills.create',null) then raise exception 'Supplier bill create permission required' using errcode='42501'; end if;
 if nullif(btrim(coalesce(p_supplier_invoice_number,'')),'') is null or p_invoice_date is null or (p_due_date is not null and p_due_date<p_invoice_date) then raise exception 'Supplier invoice number and valid invoice/due dates are required'; end if;
 if p_lines is null or jsonb_typeof(p_lines)<>'array' or jsonb_array_length(p_lines)=0 then raise exception 'At least one accepted goods receipt line is required'; end if;
 select * into v_po from procurement.purchase_orders where purchase_order_id=p_purchase_order_id and order_status in ('APPROVED','ISSUED','PARTIALLY_RECEIVED','RECEIVED') for update;
 if not found then raise exception 'Approved purchase order not found'; end if;
 if exists(select 1 from procurement.supplier_bills where supplier_organisation_id=v_po.supplier_organisation_id and supplier_invoice_number=btrim(p_supplier_invoice_number)) then raise exception 'Supplier invoice number already exists for this supplier'; end if;
 for v_line in select value from jsonb_array_elements(p_lines) loop
  select * into v_pol from procurement.purchase_order_lines where purchase_order_line_id=(v_line->>'purchase_order_line_id')::uuid and purchase_order_id=p_purchase_order_id;
  if not found then raise exception 'Supplier bill line does not belong to selected purchase order'; end if;
  select * into v_grl from procurement.goods_receipt_lines where goods_receipt_line_id=(v_line->>'goods_receipt_line_id')::uuid and purchase_order_line_id=v_pol.purchase_order_line_id for update;
  if not found then raise exception 'Supplier bill line must reference a goods receipt line for the same purchase order line'; end if;
  select coalesce(sum(d.accepted_quantity),0) into v_accepted from procurement.quality_dispositions d
   where d.goods_receipt_line_id=v_grl.goods_receipt_line_id and d.disposition_status='APPLIED' and d.disposition_code in ('ACCEPT','CONDITIONAL_ACCEPT');
  select coalesce(sum(bl.billed_quantity),0) into v_billed from procurement.supplier_bill_lines bl
   join procurement.supplier_bills sb on sb.supplier_bill_id=bl.supplier_bill_id
   where bl.goods_receipt_line_id=v_grl.goods_receipt_line_id and sb.bill_status<>'VOID';
  v_qty:=(v_line->>'billed_quantity')::numeric;v_price:=(v_line->>'unit_price')::numeric;
  v_discount:=round(coalesce((v_line->>'discount_amount')::numeric,0),4);v_tax:=round(coalesce((v_line->>'tax_amount')::numeric,0),4);v_freight:=round(coalesce((v_line->>'freight_amount')::numeric,0),4);
  if v_qty is null or v_qty<=0 or v_qty>v_accepted-v_billed then raise exception 'Billed quantity exceeds accepted uninvoiced goods receipt quantity'; end if;
  if v_price is null or v_price<>v_pol.unit_price then raise exception 'Supplier invoice unit price differs from approved purchase order price; use the approved price variance workflow'; end if;
  if v_discount<0 or v_discount>v_qty*v_price or v_tax<0 or v_freight<0 then raise exception 'Supplier bill discount, tax or freight amount is invalid'; end if;
  v_total:=round(v_qty*v_price-v_discount+v_tax+v_freight,4);
  v_subtotal:=v_subtotal+round(v_qty*v_price,4);v_discount_total:=v_discount_total+v_discount;v_tax_total:=v_tax_total+v_tax;v_freight_total:=v_freight_total+v_freight;
  v_line_no:=v_line_no+1;
 end loop;
 v_number:='BILL-'||to_char(clock_timestamp(),'YYYYMMDD')||'-'||upper(substr(replace(v_id::text,'-',''),1,8));
 insert into procurement.supplier_bills(supplier_bill_id,supplier_bill_number,supplier_organisation_id,purchase_order_id,supplier_invoice_number,currency_code,invoice_date,due_date,bill_status,subtotal,discount_total,tax_total,freight_total,bill_total,created_by)
 values(v_id,v_number,v_po.supplier_organisation_id,p_purchase_order_id,btrim(p_supplier_invoice_number),v_po.currency_code,p_invoice_date,p_due_date,'DRAFT',v_subtotal,v_discount_total,v_tax_total,v_freight_total,v_subtotal-v_discount_total+v_tax_total+v_freight_total,v_user);
 v_line_no:=0;
 for v_line in select value from jsonb_array_elements(p_lines) loop
  select * into v_pol from procurement.purchase_order_lines where purchase_order_line_id=(v_line->>'purchase_order_line_id')::uuid;
  select * into v_grl from procurement.goods_receipt_lines where goods_receipt_line_id=(v_line->>'goods_receipt_line_id')::uuid;
  v_qty:=(v_line->>'billed_quantity')::numeric;v_price:=(v_line->>'unit_price')::numeric;v_discount:=coalesce((v_line->>'discount_amount')::numeric,0);v_tax:=coalesce((v_line->>'tax_amount')::numeric,0);v_freight:=coalesce((v_line->>'freight_amount')::numeric,0);
  v_total:=round(v_qty*v_price-v_discount+v_tax+v_freight,4);v_line_no:=v_line_no+1;
  insert into procurement.supplier_bill_lines(supplier_bill_id,line_number,purchase_order_line_id,goods_receipt_line_id,description_snapshot,billed_quantity,unit_price,discount_amount,tax_amount,freight_amount,line_total)
  values(v_id,v_line_no,v_pol.purchase_order_line_id,v_grl.goods_receipt_line_id,v_pol.description_snapshot,v_qty,v_price,v_discount,v_tax,v_freight,v_total);
 end loop;
 return v_id;
end;$f$;

create or replace function public.list_supplier_bills_workspace()
returns jsonb language plpgsql stable security definer set search_path=''
as $f$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not (public.has_permission('procurement.supplier_bills.read',null) or public.has_permission('procurement.supplier_bills.create',null) or public.has_permission('procurement.supplier_bills.submit',null) or public.has_permission('procurement.supplier_bills.approve',null) or public.has_permission('procurement.supplier_bills.hold',null) or public.has_permission('procurement.supplier_bills.hold.release',null)) then raise exception 'Supplier bill read permission required' using errcode='42501'; end if;
 return jsonb_build_object('bills',coalesce((select jsonb_agg(jsonb_build_object(
  'supplier_bill_id',b.supplier_bill_id,'supplier_bill_number',b.supplier_bill_number,'supplier_invoice_number',b.supplier_invoice_number,
  'supplier_organisation_id',b.supplier_organisation_id,'supplier_name',coalesce(o.trading_name,o.legal_name),
  'purchase_order_id',b.purchase_order_id,'purchase_order_number',po.purchase_order_number,'currency_code',b.currency_code,
  'invoice_date',b.invoice_date,'due_date',b.due_date,'bill_status',b.bill_status,'subtotal',b.subtotal,
  'discount_total',b.discount_total,'tax_total',b.tax_total,'freight_total',b.freight_total,'bill_total',b.bill_total,
  'created_by',b.created_by,'submitted_by',b.submitted_by,'approved_by',b.approved_by,'approved_at',b.approved_at,
  'paid_amount',coalesce(pay.paid,0),'credit_amount',coalesce(credit.credited,0),'advance_amount',coalesce(adv.advanced,0),
  'hold_amount',coalesce(holds.held,0),'outstanding_amount',greatest(b.bill_total-coalesce(pay.paid,0)-coalesce(credit.credited,0)-coalesce(adv.advanced,0)-coalesce(holds.held,0),0),
  'holds',coalesce((select jsonb_agg(jsonb_build_object('supplier_bill_hold_id',h.supplier_bill_hold_id,'hold_amount',h.hold_amount,'reason',h.reason,'hold_status',h.hold_status,'placed_at',h.placed_at,'released_at',h.released_at) order by h.placed_at desc) from procurement.supplier_bill_holds h where h.supplier_bill_id=b.supplier_bill_id),'[]'::jsonb)
 ) order by b.invoice_date desc,b.created_at desc) from procurement.supplier_bills b
 join org.organisations o on o.organisation_id=b.supplier_organisation_id
 join procurement.purchase_orders po on po.purchase_order_id=b.purchase_order_id
 left join lateral(select sum(a.allocated_amount) paid from finance.supplier_payment_allocations a where a.supplier_bill_id=b.supplier_bill_id and a.allocation_status='ACTIVE') pay on true
 left join lateral(select sum(a.allocated_amount) credited from finance.supplier_credit_note_allocations a where a.supplier_bill_id=b.supplier_bill_id and a.allocation_status='ACTIVE') credit on true
 left join lateral(select sum(a.allocated_amount) advanced from finance.supplier_advance_allocations a where a.supplier_bill_id=b.supplier_bill_id and a.allocation_status='ACTIVE') adv on true
 left join lateral(select sum(h.hold_amount) held from procurement.supplier_bill_holds h where h.supplier_bill_id=b.supplier_bill_id and h.hold_status='ACTIVE') holds on true
 ),'[]'::jsonb));
end;$f$;

create or replace function public.submit_supplier_bill(p_supplier_bill_id uuid)
returns void language plpgsql security definer set search_path=''
as $f$
begin
 if auth.uid() is null or not public.has_permission('procurement.supplier_bills.submit',null) then raise exception 'Supplier bill submit permission required' using errcode='42501'; end if;
 perform procurement.submit_supplier_bill(p_supplier_bill_id,auth.uid());
end;$f$;

create or replace function public.approve_supplier_bill(p_supplier_bill_id uuid)
returns void language plpgsql security definer set search_path=''
as $f$
begin
 if auth.uid() is null or not public.has_permission('procurement.supplier_bills.approve',null) then raise exception 'Supplier bill approval permission required' using errcode='42501'; end if;
 perform procurement.approve_supplier_bill(p_supplier_bill_id,auth.uid());
end;$f$;

create or replace function public.place_supplier_bill_hold(p_supplier_bill_id uuid,p_hold_amount numeric,p_reason text)
returns uuid language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_b procurement.supplier_bills%rowtype;v_paid numeric;v_credit numeric;v_advance numeric;v_held numeric;v_id uuid;
begin
 if v_user is null or not public.has_permission('procurement.supplier_bills.hold',null) then raise exception 'Supplier bill hold permission required' using errcode='42501'; end if;
 if p_hold_amount is null or p_hold_amount<=0 or length(btrim(coalesce(p_reason,'')))<5 then raise exception 'Positive hold amount and reason are required'; end if;
 select * into v_b from procurement.supplier_bills where supplier_bill_id=p_supplier_bill_id for update;
 if not found or v_b.bill_status in ('DRAFT','VOID') then raise exception 'Only submitted or approved supplier bills can be placed on hold'; end if;
 select coalesce(sum(a.allocated_amount),0) into v_paid from finance.supplier_payment_allocations a where a.supplier_bill_id=p_supplier_bill_id and a.allocation_status='ACTIVE';
 select coalesce(sum(a.allocated_amount),0) into v_credit from finance.supplier_credit_note_allocations a where a.supplier_bill_id=p_supplier_bill_id and a.allocation_status='ACTIVE';
 select coalesce(sum(a.allocated_amount),0) into v_advance from finance.supplier_advance_allocations a where a.supplier_bill_id=p_supplier_bill_id and a.allocation_status='ACTIVE';
 select coalesce(sum(h.hold_amount),0) into v_held from procurement.supplier_bill_holds h where h.supplier_bill_id=p_supplier_bill_id and h.hold_status='ACTIVE';
 if v_paid+v_credit+v_advance+v_held+p_hold_amount>v_b.bill_total then raise exception 'Hold exceeds remaining supplier bill balance'; end if;
 v_id:=procurement.place_supplier_bill_hold(p_supplier_bill_id,p_hold_amount,btrim(p_reason),v_user);
 return v_id;
end;$f$;

create or replace function public.release_supplier_bill_hold(p_supplier_bill_hold_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_bill uuid;v_paid numeric;v_credit numeric;v_advance numeric;v_held numeric;v_total numeric;
begin
 if v_user is null or not public.has_permission('procurement.supplier_bills.hold.release',null) then raise exception 'Supplier bill hold release permission required' using errcode='42501'; end if;
 if length(btrim(coalesce(p_reason,'')))<5 then raise exception 'A release reason is required'; end if;
 select supplier_bill_id into v_bill from procurement.supplier_bill_holds where supplier_bill_hold_id=p_supplier_bill_hold_id for update;
 if v_bill is null then raise exception 'Supplier bill hold not found'; end if;
 perform procurement.release_supplier_bill_hold(p_supplier_bill_hold_id,v_user,btrim(p_reason));
 select bill_total into v_total from procurement.supplier_bills where supplier_bill_id=v_bill for update;
 select coalesce(sum(allocated_amount),0) into v_paid from finance.supplier_payment_allocations where supplier_bill_id=v_bill and allocation_status='ACTIVE';
 select coalesce(sum(allocated_amount),0) into v_credit from finance.supplier_credit_note_allocations where supplier_bill_id=v_bill and allocation_status='ACTIVE';
 select coalesce(sum(allocated_amount),0) into v_advance from finance.supplier_advance_allocations where supplier_bill_id=v_bill and allocation_status='ACTIVE';
 select coalesce(sum(hold_amount),0) into v_held from procurement.supplier_bill_holds where supplier_bill_id=v_bill and hold_status='ACTIVE';
 update procurement.supplier_bills set bill_status=case when v_held>0 then 'DISPUTED' when v_paid+v_credit+v_advance>=v_total then 'PAID' when v_paid+v_credit+v_advance>0 then 'PARTIALLY_PAID' else 'APPROVED' end
 where supplier_bill_id=v_bill;
end;$f$;

revoke all on function public.list_goods_receipt_candidates() from public,anon;
revoke all on function public.list_supplier_bill_candidates() from public,anon;
revoke all on function public.create_supplier_bill_draft(uuid,varchar,date,date,jsonb) from public,anon;
revoke all on function public.list_supplier_bills_workspace() from public,anon;
revoke all on function public.submit_supplier_bill(uuid) from public,anon;
revoke all on function public.approve_supplier_bill(uuid) from public,anon;
revoke all on function public.place_supplier_bill_hold(uuid,numeric,text) from public,anon;
revoke all on function public.release_supplier_bill_hold(uuid,text) from public,anon;
grant execute on function public.list_goods_receipt_candidates() to authenticated;
grant execute on function public.list_supplier_bill_candidates() to authenticated;
grant execute on function public.create_supplier_bill_draft(uuid,varchar,date,date,jsonb) to authenticated;
grant execute on function public.list_supplier_bills_workspace() to authenticated;
grant execute on function public.submit_supplier_bill(uuid) to authenticated;
grant execute on function public.approve_supplier_bill(uuid) to authenticated;
grant execute on function public.place_supplier_bill_hold(uuid,numeric,text) to authenticated;
grant execute on function public.release_supplier_bill_hold(uuid,text) to authenticated;
commit;