begin;
alter table sales.sales_orders add column if not exists idempotency_key uuid;
alter table sales.sales_orders add column if not exists request_fingerprint text;
create unique index if not exists sales_orders_idempotency_key_uq on sales.sales_orders(idempotency_key) where idempotency_key is not null;
create unique index if not exists sales_orders_one_order_per_quotation_uq on sales.sales_orders(quotation_id) where quotation_id is not null;

create or replace function public.create_sales_order_from_approved_quotation(
 p_idempotency_key uuid,p_quotation_id uuid,p_requested_delivery_date date,p_customer_reference varchar
)
returns uuid language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_q sales.quotations%rowtype;v_version sales.quotation_versions%rowtype;
 v_order_id uuid:=gen_random_uuid();v_number varchar(40);v_fingerprint text;v_existing sales.sales_orders%rowtype;
 v_line record;v_line_no integer:=0;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('sales.orders.create',null) then raise exception 'Sales order create permission required' using errcode='42501'; end if;
 if p_idempotency_key is null then raise exception 'Idempotency key is required'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_idempotency_key::text,0));
 select * into v_q from sales.quotations where quotation_id=p_quotation_id for update;
 if not found or v_q.quotation_status not in ('SENT','ACCEPTED') or v_q.approved_by is null or v_q.sent_at is null then raise exception 'Only an approved, sent and accepted customer quotation can be converted to a sales order'; end if;
 if v_q.valid_until<current_date then raise exception 'Expired quotation cannot be converted to a sales order'; end if;
 if not exists(select 1 from org.organisations o join org.organisation_roles r on r.organisation_id=o.organisation_id where o.organisation_id=v_q.organisation_id and o.organisation_status='ACTIVE' and r.role_code='CUSTOMER' and r.role_status='ACTIVE') then raise exception 'An active customer organisation is required'; end if;
 select * into v_version from sales.quotation_versions where quotation_id=p_quotation_id and version_no=v_q.current_version_no;
 if not found then raise exception 'Current approved quotation version is missing'; end if;
 if not exists(select 1 from sales.quotation_lines where quotation_id=p_quotation_id and version_no=v_q.current_version_no) then raise exception 'Quotation has no lines to convert'; end if;
 v_fingerprint:=md5(concat_ws('|',p_quotation_id,v_q.current_version_no,p_requested_delivery_date,p_customer_reference));
 select * into v_existing from sales.sales_orders where idempotency_key=p_idempotency_key;
 if found then
  if v_existing.request_fingerprint<>v_fingerprint then raise exception 'Sales order idempotency key reused with different data'; end if;
  return v_existing.sales_order_id;
 end if;
 if exists(select 1 from sales.sales_orders where quotation_id=p_quotation_id) then raise exception 'This quotation has already been converted into a sales order'; end if;
 v_number:='SO-'||to_char(current_date,'YYYYMMDD')||'-'||upper(substr(replace(p_idempotency_key::text,'-',''),1,8));
 insert into sales.sales_orders(sales_order_id,sales_order_number,organisation_id,quotation_id,quotation_version_no,currency_code,order_status,order_date,requested_delivery_date,customer_reference,payment_terms_snapshot,credit_status_snapshot,subtotal,discount_total,tax_total,grand_total,created_by,idempotency_key,request_fingerprint)
 values(v_order_id,v_number,v_q.organisation_id,p_quotation_id,v_q.current_version_no,v_version.currency_code,'DRAFT',current_date,p_requested_delivery_date,nullif(btrim(p_customer_reference),''),v_q.payment_terms_snapshot,'NOT_CHECKED',v_version.subtotal,v_version.discount_total,v_version.tax_total,v_version.grand_total,v_user,p_idempotency_key,v_fingerprint);
 for v_line in select * from sales.quotation_lines where quotation_id=p_quotation_id and version_no=v_q.current_version_no order by line_no loop
  v_line_no:=v_line_no+1;
  insert into sales.sales_order_lines(sales_order_id,line_no,product_id,product_variant_id,description_snapshot,unit_id,ordered_quantity,unit_price,discount_amount,tax_amount,line_total,price_source,discount_request_id)
  values(v_order_id,v_line_no,v_line.product_id,v_line.product_variant_id,v_line.description_snapshot,v_line.unit_id,v_line.quantity,v_line.unit_price,v_line.discount_amount,v_line.tax_amount,v_line.line_total,v_line.price_source,v_line.discount_request_id);
 end loop;
 update sales.quotations set quotation_status='CONVERTED' where quotation_id=p_quotation_id;
 return v_order_id;
end;$f$;

revoke all on function public.create_sales_order_from_approved_quotation(uuid,uuid,date,varchar) from public,anon;
grant execute on function public.create_sales_order_from_approved_quotation(uuid,uuid,date,varchar) to authenticated;
comment on function public.create_sales_order_from_approved_quotation(uuid,uuid,date,varchar) is 'Creates an idempotent DRAFT sales order from the current approved and sent quotation version. It does not confirm the order, reserve inventory or bypass customer credit controls.';
commit;