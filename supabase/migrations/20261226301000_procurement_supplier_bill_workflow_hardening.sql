begin;

insert into identity.permissions(permission_code,permission_name,domain_code,resource_code,action_code,permission_description,is_sensitive)
values
('procurement.supplier_bills.submit','Submit supplier bills','PROCUREMENT','SUPPLIER_BILLS','SUBMIT','Submit matched supplier bills for independent approval.',true),
('procurement.supplier_bills.approve','Approve supplier bills','PROCUREMENT','SUPPLIER_BILLS','APPROVE','Approve submitted supplier bills; submitter cannot approve own bill.',true),
('procurement.supplier_bills.hold','Place supplier bill holds','PROCUREMENT','SUPPLIER_BILLS','HOLD','Place a documented hold against unpaid supplier bill balances.',true),
('procurement.supplier_bills.hold.release','Release supplier bill holds','PROCUREMENT','SUPPLIER_BILLS','RELEASE_HOLD','Release an active supplier bill hold with a documented reason.',true)
on conflict(permission_code) do update set permission_name=excluded.permission_name,permission_description=excluded.permission_description,is_active=true,is_sensitive=excluded.is_sensitive;

create or replace function public.list_supplier_bill_candidates()
returns jsonb language plpgsql stable security definer set search_path=''
as $f$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.supplier_bills.create',null) then raise exception 'Supplier bill create permission required' using errcode='42501'; end if;
 return jsonb_build_object('orders',coalesce((
  select jsonb_agg(jsonb_build_object(
   'purchase_order_id',po.purchase_order_id,'purchase_order_number',po.purchase_order_number,
   'supplier_organisation_id',po.supplier_organisation_id,'supplier_name',coalesce(o.trading_name,o.legal_name),
   'currency_code',po.currency_code,
   'lines',coalesce((select jsonb_agg(jsonb_build_object(
    'purchase_order_line_id',pl.purchase_order_line_id,'description',pl.description_snapshot,
    'product_id',pl.product_id,'product_name',cp.product_name,'ordered_quantity',pl.ordered_quantity,
    'unit_id',pl.unit_id,'unit_price',pl.unit_price,'goods_receipt_line_id',gr.goods_receipt_line_id,
    'goods_receipt_number',grh.goods_receipt_number,'accepted_quantity',a.accepted_quantity,
    'billed_quantity',b.billed_quantity,'remaining_quantity',greatest(0,a.accepted_quantity-b.billed_quantity)
   ) order by pl.line_number,grh.received_at)
   from procurement.purchase_order_lines pl
   join lateral (
    select grl.goods_receipt_line_id,grl.received_quantity,grl.purchase_order_line_id,grl.goods_receipt_id
    from procurement.goods_receipt_lines grl
    join procurement.goods_receipts grh2 on grh2.goods_receipt_id=grl.goods_receipt_id
    where grl.purchase_order_line_id=pl.purchase_order_line_id and grh2.receipt_status not in ('VOID','CANCELLED')
   ) gr on true
   join procurement.goods_receipts grh on grh.goods_receipt_id=gr.goods_receipt_id
   join catalog.products cp on cp.product_id=pl.product_id
   cross join lateral (
    select coalesce(sum(qd.disposition_quantity),0) accepted_quantity
    from procurement.quality_inspection_lines qil
    join procurement.quality_dispositions qd on qd.inspection_line_id=qil.inspection_line_id
    where qil.goods_receipt_line_id=gr.goods_receipt_line_id and qd.disposition_type='ACCEPT'
      and qd.disposition_status in ('AUTHORISED','APPLIED')
   ) a
   cross join lateral (
    select coalesce(sum(sbl.billed_quantity),0) billed_quantity
    from procurement.supplier_bill_lines sbl
    join procurement.supplier_bills sb on sb.supplier_bill_id=sbl.supplier_bill_id
    where sbl.goods_receipt_line_id=gr.goods_receipt_line_id and sb.bill_status<>'VOID'
   ) b
   where pl.purchase_order_id=po.purchase_order_id and a.accepted_quantity>b.billed_quantity
  ),'[]'::jsonb)
  ) order by po.order_date desc)
  from procurement.purchase_orders po
  join org.organisations o on o.organisation_id=po.supplier_organisation_id
  where po.order_status in ('ISSUED','PARTIALLY_RECEIVED','FULLY_RECEIVED')
    and exists(select 1 from procurement.purchase_order_lines pl
      join procurement.goods_receipt_lines grl on grl.purchase_order_line_id=pl.purchase_order_line_id
      join procurement.quality_inspection_lines qil on qil.goods_receipt_line_id=grl.goods_receipt_line_id
      join procurement.quality_dispositions qd on qd.inspection_line_id=qil.inspection_line_id
      where pl.purchase_order_id=po.purchase_order_id and qd.disposition_type='ACCEPT'
        and qd.disposition_status in ('AUTHORISED','APPLIED'))
 ),'[]'::jsonb));
end;$f$;

create or replace function public.create_supplier_bill_draft(
 p_purchase_order_id uuid,p_supplier_invoice_number varchar,p_invoice_date date,p_due_date date,p_lines jsonb
)
returns uuid language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_po procurement.purchase_orders%rowtype;v_id uuid:=gen_random_uuid();v_line jsonb;v_no integer:=0;
 v_po_line procurement.purchase_order_lines%rowtype;v_gr procurement.goods_receipt_lines%rowtype;
 v_qty numeric(20,6);v_price numeric(20,4);v_discount numeric(20,4);v_tax numeric(20,4);v_freight numeric(20,4);v_accepted numeric(20,6);v_billed numeric(20,6);v_total numeric(20,4);
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.supplier_bills.create',null) then raise exception 'Supplier bill create permission required' using errcode='42501'; end if;
 if p_supplier_invoice_number is null or btrim(p_supplier_invoice_number)='' or p_invoice_date is null or p_due_date is not null and p_due_date<p_invoice_date then raise exception 'Valid supplier invoice number and dates are required'; end if;
 if p_lines is null or jsonb_typeof(p_lines) is distinct from 'array' or jsonb_array_length(p_lines)=0 then raise exception 'At least one bill line is required'; end if;
 select * into v_po from procurement.purchase_orders where purchase_order_id=p_purchase_order_id and order_status in ('ISSUED','PARTIALLY_RECEIVED','FULLY_RECEIVED') for update;
 if not found then raise exception 'Only issued purchase orders with receipts can be billed'; end if;
 perform pg_advisory_xact_lock(hashtextextended(v_po.supplier_organisation_id::text||':'||upper(btrim(p_supplier_invoice_number)),0));
 if exists(select 1 from procurement.supplier_bills where supplier_organisation_id=v_po.supplier_organisation_id and upper(supplier_invoice_number)=upper(btrim(p_supplier_invoice_number)) and bill_status<>'VOID') then raise exception 'Supplier invoice number already exists for this supplier'; end if;
 if exists(select 1 from (select value->>'goods_receipt_line_id' id,count(*) c from jsonb_array_elements(p_lines) group by value->>'goods_receipt_line_id') x where x.c>1) then raise exception 'A goods receipt line may appear only once per bill'; end if;
 insert into procurement.supplier_bills(supplier_bill_number,supplier_organisation_id,purchase_order_id,currency_code,supplier_invoice_number,invoice_date,due_date,created_by)
 values('SB-DRAFT-'||upper(substr(replace(v_id::text,'-',''),1,12)),v_po.supplier_organisation_id,v_po.purchase_order_id,v_po.currency_code,btrim(p_supplier_invoice_number),p_invoice_date,p_due_date,v_user)
 returning supplier_bill_id into v_id;
 for v_line in select value from jsonb_array_elements(p_lines) loop
  v_no:=v_no+1;
  select * into v_po_line from procurement.purchase_order_lines where purchase_order_line_id=(v_line->>'purchase_order_line_id')::uuid and purchase_order_id=p_purchase_order_id;
  if not found then raise exception 'Bill line does not belong to selected purchase order'; end if;
  select * into v_gr from procurement.goods_receipt_lines where goods_receipt_line_id=(v_line->>'goods_receipt_line_id')::uuid and purchase_order_line_id=v_po_line.purchase_order_line_id;
  if not found then raise exception 'Receipt line does not match the purchase order line'; end if;
  v_qty:=(v_line->>'billed_quantity')::numeric;v_price:=(v_line->>'unit_price')::numeric;
  v_discount:=coalesce((v_line->>'discount_amount')::numeric,0);v_tax:=coalesce((v_line->>'tax_amount')::numeric,0);v_freight:=coalesce((v_line->>'freight_amount')::numeric,0);
  if v_qty is null or v_price is null or v_qty<=0 or v_price<0 or v_discount is null or v_tax is null or v_freight is null or v_discount<0 or v_tax<0 or v_freight<0 then raise exception 'Bill line quantities and amounts must be valid non-negative values'; end if;
  select coalesce(sum(qd.disposition_quantity),0) into v_accepted
  from procurement.quality_inspection_lines qil join procurement.quality_dispositions qd on qd.inspection_line_id=qil.inspection_line_id
  where qil.goods_receipt_line_id=v_gr.goods_receipt_line_id and qd.disposition_type='ACCEPT' and qd.disposition_status in ('AUTHORISED','APPLIED');
  select coalesce(sum(sbl.billed_quantity),0) into v_billed from procurement.supplier_bill_lines sbl join procurement.supplier_bills sb on sb.supplier_bill_id=sbl.supplier_bill_id where sbl.goods_receipt_line_id=v_gr.goods_receipt_line_id and sb.bill_status<>'VOID';
  if v_qty>v_accepted-v_billed then raise exception 'Billed quantity exceeds accepted and unbilled receipt quantity'; end if;
  v_total:=round(v_qty*v_price-v_discount+v_tax+v_freight,4);
  if v_total<0 then raise exception 'Bill line total cannot be negative'; end if;
  insert into procurement.supplier_bill_lines(supplier_bill_id,purchase_order_line_id,goods_receipt_line_id,line_number,billed_quantity,unit_price,discount_amount,tax_amount,freight_amount,line_total,description_snapshot)
  values(v_id,v_po_line.purchase_order_line_id,v_gr.goods_receipt_line_id,v_no,v_qty,v_price,v_discount,v_tax,v_freight,v_total,v_po_line.description_snapshot);
 end loop;
 update procurement.supplier_bills b set subtotal=x.subtotal,discount_total=x.discount_total,tax_total=x.tax_total,freight_total=x.freight_total,bill_total=x.bill_total,updated_at=now()
 from (select coalesce(sum(billed_quantity*unit_price),0) subtotal,coalesce(sum(discount_amount),0) discount_total,coalesce(sum(tax_amount),0) tax_total,coalesce(sum(freight_amount),0) freight_total,coalesce(sum(line_total),0) bill_total from procurement.supplier_bill_lines where supplier_bill_id=v_id) x
 where b.supplier_bill_id=v_id;
 insert into procurement.supplier_bill_events(supplier_bill_id,event_type,event_data,actor_id)
 values(v_id,'DRAFT_CREATED',jsonb_build_object('supplier_invoice_number',p_supplier_invoice_number,'purchase_order_id',p_purchase_order_id),v_user);
 return v_id;
end;$f$;

create or replace function public.list_supplier_bills_workspace()
returns jsonb language plpgsql stable security definer set search_path=''
as $f$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.supplier_bills.read',null) then raise exception 'Supplier bill read permission required' using errcode='42501'; end if;
 return jsonb_build_object('bills',coalesce((
  select jsonb_agg(jsonb_build_object(
   'supplier_bill_id',b.supplier_bill_id,'supplier_bill_number',b.supplier_bill_number,'supplier_invoice_number',b.supplier_invoice_number,
   'supplier_name',coalesce(o.trading_name,o.legal_name),'purchase_order_number',po.purchase_order_number,
   'currency_code',b.currency_code,'invoice_date',b.invoice_date,'due_date',b.due_date,'bill_status',b.bill_status,'bill_total',b.bill_total,
   'holds',coalesce((select jsonb_agg(jsonb_build_object('supplier_bill_hold_id',h.supplier_bill_hold_id,'hold_amount',h.hold_amount,'currency_code',h.currency_code,'hold_status',h.hold_status,'hold_reason',h.hold_reason) order by h.created_at desc) from procurement.supplier_bill_holds h where h.supplier_bill_id=b.supplier_bill_id),'[]'::jsonb)
  ) order by b.created_at desc)
  from procurement.supplier_bills b join org.organisations o on o.organisation_id=b.supplier_organisation_id
  join procurement.purchase_orders po on po.purchase_order_id=b.purchase_order_id
 ),'[]'::jsonb));
end;$f$;

create or replace function public.submit_supplier_bill(p_supplier_bill_id uuid)
returns void language plpgsql security definer set search_path=''
as $f$
declare
 v_user uuid:=auth.uid();
 v_bill procurement.supplier_bills%rowtype;
 v_line record;
 v_accepted numeric(20,6);
 v_billed numeric(20,6);
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.supplier_bills.submit',null) then raise exception 'Supplier bill submit permission required' using errcode='42501'; end if;
 select * into v_bill from procurement.supplier_bills where supplier_bill_id=p_supplier_bill_id for update;
 if not found or v_bill.bill_status<>'DRAFT' then raise exception 'Only draft supplier bills can be submitted'; end if;
 perform 1 from procurement.purchase_orders where purchase_order_id=v_bill.purchase_order_id for update;
 for v_line in
  select sbl.supplier_bill_line_id,sbl.goods_receipt_line_id,sbl.purchase_order_line_id,sbl.billed_quantity,sbl.unit_price,pol.unit_price as po_unit_price
  from procurement.supplier_bill_lines sbl
  join procurement.purchase_order_lines pol on pol.purchase_order_line_id=sbl.purchase_order_line_id
  where sbl.supplier_bill_id=p_supplier_bill_id
  order by sbl.goods_receipt_line_id
 loop
  perform 1 from procurement.goods_receipt_lines where goods_receipt_line_id=v_line.goods_receipt_line_id for update;
  select coalesce(sum(qd.disposition_quantity),0) into v_accepted
  from procurement.quality_inspection_lines qil
  join procurement.quality_dispositions qd on qd.inspection_line_id=qil.inspection_line_id
  where qil.goods_receipt_line_id=v_line.goods_receipt_line_id
    and qd.disposition_type='ACCEPT' and qd.disposition_status in ('AUTHORISED','APPLIED');
  select coalesce(sum(sbl.billed_quantity),0) into v_billed
  from procurement.supplier_bill_lines sbl
  join procurement.supplier_bills sb on sb.supplier_bill_id=sbl.supplier_bill_id
  where sbl.goods_receipt_line_id=v_line.goods_receipt_line_id and sb.bill_status<>'VOID';
  if v_billed>v_accepted then
   raise exception 'Cumulative billed quantity exceeds accepted quantity for receipt line %',v_line.goods_receipt_line_id;
  end if;
  if v_line.unit_price<>v_line.po_unit_price then
   raise exception 'Supplier bill price must match the approved purchase order price';
  end if;
 end loop;
 perform procurement.submit_supplier_bill(p_supplier_bill_id,v_user);
end;$f$;

create or replace function public.approve_supplier_bill(p_supplier_bill_id uuid)
returns void language plpgsql security definer set search_path=''
as $f$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.supplier_bills.approve',null) then raise exception 'Supplier bill approval permission required' using errcode='42501'; end if;
 perform procurement.approve_supplier_bill(p_supplier_bill_id,auth.uid());
end;$f$;

create or replace function public.place_supplier_bill_hold(p_supplier_bill_id uuid,p_hold_amount numeric,p_reason text)
returns uuid language plpgsql security definer set search_path=''
as $f$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.supplier_bills.hold',null) then raise exception 'Supplier bill hold permission required' using errcode='42501'; end if;
 if p_reason is null or length(btrim(p_reason))<5 then raise exception 'A documented hold reason is required'; end if;
 return procurement.place_supplier_bill_hold(p_supplier_bill_id,p_hold_amount,btrim(p_reason),auth.uid());
end;$f$;

create or replace function public.release_supplier_bill_hold(p_supplier_bill_hold_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $f$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.supplier_bills.hold.release',null) then raise exception 'Supplier bill hold release permission required' using errcode='42501'; end if;
 if p_reason is null or length(btrim(p_reason))<5 then raise exception 'A documented release reason is required'; end if;
 perform procurement.release_supplier_bill_hold(p_supplier_bill_hold_id,auth.uid(),btrim(p_reason));
end;$f$;

revoke all on function public.list_supplier_bill_candidates() from public,anon;
revoke all on function public.create_supplier_bill_draft(uuid,varchar,date,date,jsonb) from public,anon;
revoke all on function public.list_supplier_bills_workspace() from public,anon;
revoke all on function public.submit_supplier_bill(uuid) from public,anon;
revoke all on function public.approve_supplier_bill(uuid) from public,anon;
revoke all on function public.place_supplier_bill_hold(uuid,numeric,text) from public,anon;
revoke all on function public.release_supplier_bill_hold(uuid,text) from public,anon;
grant execute on function public.list_supplier_bill_candidates() to authenticated;
grant execute on function public.create_supplier_bill_draft(uuid,varchar,date,date,jsonb) to authenticated;
grant execute on function public.list_supplier_bills_workspace() to authenticated;
grant execute on function public.submit_supplier_bill(uuid) to authenticated;
grant execute on function public.approve_supplier_bill(uuid) to authenticated;
grant execute on function public.place_supplier_bill_hold(uuid,numeric,text) to authenticated;
grant execute on function public.release_supplier_bill_hold(uuid,text) to authenticated;

commit;
