begin;
insert into identity.permissions(permission_code,permission_name,domain_code,resource_code,action_code,permission_description,is_sensitive)
values
('procurement.supplier_bills.submit','Submit supplier bills for approval','PROCUREMENT','SUPPLIER_BILLS','SUBMIT','Submit matched supplier bills into the independent approval process.',true),
('procurement.supplier_bills.hold','Place a hold on an approved supplier bill','PROCUREMENT','SUPPLIER_BILLS','HOLD','Place a documented hold on an unpaid supplier bill balance.',true),
('procurement.supplier_bills.hold.release','Release a supplier bill hold','PROCUREMENT','SUPPLIER_BILLS','RELEASE_HOLD','Release a documented supplier bill hold.',true)
on conflict(permission_code) do update set permission_name=excluded.permission_name,permission_description=excluded.permission_description,is_active=true,is_sensitive=excluded.is_sensitive;

create or replace function public.list_supplier_bills_workspace()
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_result jsonb;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.supplier_bills.read',null) then raise exception 'You do not have permission to view supplier bills' using errcode='42501'; end if;
 select jsonb_build_object('bills',coalesce((
  select jsonb_agg(jsonb_build_object(
   'supplier_bill_id',b.supplier_bill_id,'supplier_bill_number',b.supplier_bill_number,
   'supplier_organisation_id',b.supplier_organisation_id,'supplier_name',coalesce(o.trading_name,o.legal_name),
   'purchase_order_id',b.purchase_order_id,'purchase_order_number',po.purchase_order_number,
   'currency_code',b.currency_code,'supplier_invoice_number',b.supplier_invoice_number,
   'invoice_date',b.invoice_date,'due_date',b.due_date,'bill_status',b.bill_status,
   'bill_total',b.bill_total,'created_by',b.created_by,'submitted_by',b.submitted_by,'approved_by',b.approved_by,
   'lines',coalesce((select jsonb_agg(jsonb_build_object(
    'supplier_bill_line_id',l.supplier_bill_line_id,'purchase_order_line_id',l.purchase_order_line_id,
    'goods_receipt_line_id',l.goods_receipt_line_id,'description_snapshot',l.description_snapshot,
    'billed_quantity',l.billed_quantity,'unit_price',l.unit_price,'discount_amount',l.discount_amount,
    'tax_amount',l.tax_amount,'freight_amount',l.freight_amount,'line_total',l.line_total
   ) order by l.line_number) from procurement.supplier_bill_lines l where l.supplier_bill_id=b.supplier_bill_id),'[]'::jsonb),
   'holds',coalesce((select jsonb_agg(jsonb_build_object(
    'supplier_bill_hold_id',h.supplier_bill_hold_id,'hold_amount',h.hold_amount,
    'currency_code',h.currency_code,'hold_reason',h.hold_reason,'hold_status',h.hold_status,
    'created_by',h.created_by,'released_by',h.released_by,'release_reason',h.release_reason
   ) order by h.created_at desc) from procurement.supplier_bill_holds h where h.supplier_bill_id=b.supplier_bill_id),'[]'::jsonb)
  ) order by b.created_at desc)
  from procurement.supplier_bills b join org.organisations o on o.organisation_id=b.supplier_organisation_id
  join procurement.purchase_orders po on po.purchase_order_id=b.purchase_order_id
 ),'[]'::jsonb)) into v_result;
 return v_result;
end;$function$;

create or replace function public.create_supplier_bill_draft(
 p_purchase_order_id uuid,p_supplier_invoice_number varchar,p_invoice_date date,p_due_date date,p_lines jsonb
)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid();v_po procurement.purchase_orders%rowtype;v_id uuid:=gen_random_uuid();v_line jsonb;v_pol procurement.purchase_order_lines%rowtype;v_grl procurement.goods_receipt_lines%rowtype;v_count integer:=0;v_qty numeric;v_price numeric;v_discount numeric;v_tax numeric;v_freight numeric;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.supplier_bills.create',null) then raise exception 'You do not have permission to record supplier bills' using errcode='42501'; end if;
 if nullif(btrim(p_supplier_invoice_number),'') is null or p_invoice_date is null or (p_due_date is not null and p_due_date<p_invoice_date) then raise exception 'Supplier invoice number and valid invoice/due dates are required'; end if;
 if jsonb_typeof(p_lines)<>'array' or jsonb_array_length(p_lines)=0 then raise exception 'At least one accepted receipt line is required'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_purchase_order_id::text||':'||upper(btrim(p_supplier_invoice_number)),0));
 select * into v_po from procurement.purchase_orders where purchase_order_id=p_purchase_order_id for update;
 if not found or v_po.order_status not in ('APPROVED','ISSUED','PARTIALLY_RECEIVED','CLOSED') then raise exception 'Supplier bill must reference an authorised purchase order'; end if;
 if exists(select 1 from procurement.supplier_bills where supplier_organisation_id=v_po.supplier_organisation_id and upper(supplier_invoice_number)=upper(btrim(p_supplier_invoice_number)) and bill_status<>'VOID') then raise exception 'This supplier invoice number has already been recorded'; end if;
 if exists(select 1 from (select value->>'goods_receipt_line_id' id,count(*) c from jsonb_array_elements(p_lines) group by value->>'goods_receipt_line_id') x where x.c>1) then raise exception 'A goods receipt line may appear only once per bill'; end if;
 insert into procurement.supplier_bills(supplier_bill_id,supplier_bill_number,supplier_organisation_id,purchase_order_id,currency_code,supplier_invoice_number,invoice_date,due_date,bill_status,created_by)
 values(v_id,'SB-'||to_char(clock_timestamp(),'YYYYMMDD')||'-'||upper(substr(replace(v_id::text,'-',''),1,8)),v_po.supplier_organisation_id,v_po.purchase_order_id,v_po.currency_code,btrim(p_supplier_invoice_number),p_invoice_date,p_due_date,'DRAFT',v_user);
 for v_line in select value from jsonb_array_elements(p_lines) loop
  v_count:=v_count+1;
  select * into v_pol from procurement.purchase_order_lines where purchase_order_line_id=(v_line->>'purchase_order_line_id')::uuid and purchase_order_id=p_purchase_order_id;
  if not found then raise exception 'Bill PO line does not belong to selected purchase order'; end if;
  select * into v_grl from procurement.goods_receipt_lines where goods_receipt_line_id=(v_line->>'goods_receipt_line_id')::uuid;
  if not found or v_grl.purchase_order_line_id<>v_pol.purchase_order_line_id then raise exception 'Bill line must match a receipt line for the same PO line'; end if;
  v_qty:=(v_line->>'billed_quantity')::numeric;v_price:=(v_line->>'unit_price')::numeric;
  v_discount:=coalesce((v_line->>'discount_amount')::numeric,0);v_tax:=coalesce((v_line->>'tax_amount')::numeric,0);v_freight:=coalesce((v_line->>'freight_amount')::numeric,0);
  if v_qty is null or v_qty<=0 or v_price is null or v_price<0 or v_discount<0 or v_tax<0 or v_freight<0 or v_discount>v_qty*v_price then raise exception 'Invalid supplier bill line quantities or amounts'; end if;
  insert into procurement.supplier_bill_lines(supplier_bill_id,purchase_order_line_id,goods_receipt_line_id,line_number,billed_quantity,unit_price,discount_amount,tax_amount,freight_amount,line_total,description_snapshot)
  values(v_id,v_pol.purchase_order_line_id,v_grl.goods_receipt_line_id,v_count,v_qty,v_price,v_discount,v_tax,v_freight,v_qty*v_price-v_discount+v_tax+v_freight,v_pol.description_snapshot);
 end loop;
 insert into procurement.supplier_bill_events(supplier_bill_id,event_type,event_data,actor_id)
 values(v_id,'DRAFT_CREATED',jsonb_build_object('supplier_invoice_number',btrim(p_supplier_invoice_number),'line_count',v_count),v_user);
 return v_id;
end;$function$;

create or replace function public.submit_supplier_bill(p_supplier_bill_id uuid)
returns void language plpgsql security definer set search_path=''
as $function$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.supplier_bills.submit',null) then raise exception 'You do not have permission to submit supplier bills' using errcode='42501'; end if;
 perform procurement.submit_supplier_bill(p_supplier_bill_id,auth.uid());
end;$function$;

create or replace function public.place_supplier_bill_hold(p_supplier_bill_id uuid,p_hold_amount numeric,p_reason text)
returns uuid language plpgsql security definer set search_path=''
as $function$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.supplier_bills.hold',null) then raise exception 'You do not have permission to place supplier bill holds' using errcode='42501'; end if;
 if length(btrim(coalesce(p_reason,'')))<5 then raise exception 'A hold reason of at least five characters is required'; end if;
 return procurement.place_supplier_bill_hold(p_supplier_bill_id,p_hold_amount,btrim(p_reason),auth.uid());
end;$function$;

create or replace function public.release_supplier_bill_hold(p_supplier_bill_hold_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $function$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.supplier_bills.hold.release',null) then raise exception 'You do not have permission to release supplier bill holds' using errcode='42501'; end if;
 if length(btrim(coalesce(p_reason,'')))<5 then raise exception 'A release reason of at least five characters is required'; end if;
 perform procurement.release_supplier_bill_hold(p_supplier_bill_hold_id,auth.uid(),btrim(p_reason));
end;$function$;

revoke all on function public.list_supplier_bills_workspace() from public,anon;
revoke all on function public.create_supplier_bill_draft(uuid,varchar,date,date,jsonb) from public,anon;
revoke all on function public.submit_supplier_bill(uuid) from public,anon;
revoke all on function public.place_supplier_bill_hold(uuid,numeric,text) from public,anon;
revoke all on function public.release_supplier_bill_hold(uuid,text) from public,anon;
grant execute on function public.list_supplier_bills_workspace() to authenticated;
grant execute on function public.create_supplier_bill_draft(uuid,varchar,date,date,jsonb) to authenticated;
grant execute on function public.submit_supplier_bill(uuid) to authenticated;
grant execute on function public.place_supplier_bill_hold(uuid,numeric,text) to authenticated;
grant execute on function public.release_supplier_bill_hold(uuid,text) to authenticated;
comment on function public.create_supplier_bill_draft(uuid,varchar,date,date,jsonb) is 'Creates a draft supplier bill from a PO and matching goods receipt lines; line trigger requires an authorised accepted disposition.';
comment on function public.submit_supplier_bill(uuid) is 'Submits a supplier bill after server-side accepted quantity and PO price checks; does not approve it.';
commit;