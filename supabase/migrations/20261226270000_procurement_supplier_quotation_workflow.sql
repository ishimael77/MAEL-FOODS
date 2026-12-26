begin;
alter table procurement.supplier_quotations add column if not exists idempotency_key uuid;
alter table procurement.supplier_quotations add column if not exists request_fingerprint text;
create unique index if not exists supplier_quotations_idempotency_key_uq on procurement.supplier_quotations(idempotency_key) where idempotency_key is not null;

insert into identity.permissions(permission_code,permission_name,domain_code,resource_code,action_code,permission_description,is_sensitive)
values
('procurement.supplier_quotations.read','View supplier quotations','PROCUREMENT','SUPPLIER_QUOTATIONS','READ','View supplier quotations and evaluation history.',false),
('procurement.supplier_quotations.record','Record supplier quotations','PROCUREMENT','SUPPLIER_QUOTATIONS','RECORD','Record supplier quotation details and commercial terms.',true),
('procurement.supplier_quotations.evaluate','Evaluate supplier quotations','PROCUREMENT','SUPPLIER_QUOTATIONS','EVALUATE','Record documented price, quality, delivery and compliance evaluation.',true)
on conflict(permission_code) do update set permission_name=excluded.permission_name,permission_description=excluded.permission_description,is_active=true,is_sensitive=excluded.is_sensitive;

create or replace function public.list_supplier_quotation_reference_data()
returns jsonb language plpgsql stable security definer set search_path=''
as $f$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.supplier_quotations.record',null) then raise exception 'Supplier quotation record permission required' using errcode='42501'; end if;
 return jsonb_build_object(
  'suppliers',coalesce((select jsonb_agg(jsonb_build_object('organisation_id',o.organisation_id,'organisation_name',coalesce(o.trading_name,o.legal_name)) order by coalesce(o.trading_name,o.legal_name))
   from org.organisations o join org.organisation_roles r on r.organisation_id=o.organisation_id
   where r.role_code='SUPPLIER' and r.role_status='ACTIVE' and o.organisation_status='ACTIVE'),'[]'::jsonb),
  'products',coalesce((select jsonb_agg(jsonb_build_object('product_id',p.product_id,'product_name',p.product_name,'product_code',p.product_code,'default_unit_id',p.default_unit_id) order by p.product_name) from catalog.products p where p.is_active),'[]'::jsonb),
  'units',coalesce((select jsonb_agg(jsonb_build_object('unit_id',u.unit_id,'unit_name',u.unit_name,'unit_code',u.unit_code) order by u.unit_name) from core.measurement_units u where u.is_active),'[]'::jsonb),
  'currencies',coalesce((select jsonb_agg(jsonb_build_object('currency_code',c.currency_code,'currency_name',c.currency_name) order by c.currency_code) from core.currencies c where c.is_active),'[]'::jsonb)
 );
end;$f$;

create or replace function public.list_supplier_quotations_workspace()
returns jsonb language plpgsql stable security definer set search_path=''
as $f$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.supplier_quotations.read',null) and not public.has_permission('procurement.supplier_quotations.evaluate',null) then raise exception 'Supplier quotation read permission required' using errcode='42501'; end if;
 return jsonb_build_object('quotations',coalesce((select jsonb_agg(jsonb_build_object(
  'supplier_quotation_id',q.supplier_quotation_id,'supplier_quotation_number',q.supplier_quotation_number,
  'supplier_organisation_id',q.supplier_organisation_id,'supplier_name',coalesce(o.trading_name,o.legal_name),
  'rfq_id',q.rfq_id,'currency_code',q.currency_code,'quotation_date',q.quotation_date,
  'valid_until',q.valid_until,'quotation_status',q.quotation_status,'payment_terms_snapshot',q.payment_terms_snapshot,
  'delivery_terms_snapshot',q.delivery_terms_snapshot,'received_at',q.received_at,
  'lines',coalesce((select jsonb_agg(jsonb_build_object(
   'supplier_quotation_line_id',l.supplier_quotation_line_id,'line_number',l.line_number,
   'product_id',l.product_id,'product_name',p.product_name,'product_code',p.product_code,
   'quoted_quantity',l.quoted_quantity,'unit_id',l.unit_id,'unit_name',u.unit_name,
   'unit_price',l.unit_price,'tax_amount',l.tax_amount,'freight_amount',l.freight_amount,
   'estimated_lead_time_days',l.estimated_lead_time_days,'quality_specification_snapshot',l.quality_specification_snapshot
  ) order by l.line_number) from procurement.supplier_quotation_lines l
   join catalog.products p on p.product_id=l.product_id join core.measurement_units u on u.unit_id=l.unit_id
   where l.supplier_quotation_id=q.supplier_quotation_id),'[]'::jsonb),
  'evaluations',coalesce((select jsonb_agg(jsonb_build_object(
   'evaluation_id',e.evaluation_id,'evaluated_by',e.evaluated_by,'evaluated_at',e.evaluated_at,
   'price_score',e.price_score,'quality_score',e.quality_score,'delivery_score',e.delivery_score,
   'compliance_score',e.compliance_score,'total_score',e.total_score,'recommendation',e.recommendation,
   'evaluation_notes',e.evaluation_notes
  ) order by e.evaluated_at desc) from procurement.supplier_quote_evaluations e
   where e.supplier_quotation_id=q.supplier_quotation_id),'[]'::jsonb)
 ) order by q.received_at desc) from procurement.supplier_quotations q
 join org.organisations o on o.organisation_id=q.supplier_organisation_id),'[]'::jsonb));
end;$f$;

create or replace function public.create_supplier_quotation(
 p_idempotency_key uuid,p_supplier_quotation_number varchar,p_supplier_organisation_id uuid,
 p_rfq_id uuid,p_currency_code varchar,p_quotation_date date,p_valid_until date,
 p_payment_terms jsonb,p_delivery_terms jsonb,p_supplier_document_id uuid,p_lines jsonb
)
returns uuid language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_id uuid:=gen_random_uuid();v_line jsonb;v_no integer:=0;v_fingerprint text;v_existing procurement.supplier_quotations%rowtype;
 v_product uuid;v_unit uuid;v_qty numeric;v_price numeric;v_tax numeric;v_freight numeric;v_variant uuid;v_lead integer;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.supplier_quotations.record',null) then raise exception 'Supplier quotation record permission required' using errcode='42501'; end if;
 if p_idempotency_key is null or nullif(btrim(p_supplier_quotation_number),'') is null or p_quotation_date is null or p_valid_until is not null and p_valid_until<p_quotation_date then raise exception 'Quotation number, idempotency key and valid quotation dates are required'; end if;
 if p_lines is null or jsonb_typeof(p_lines)<>'array' or jsonb_array_length(p_lines)=0 then raise exception 'At least one quoted product line is required'; end if;
 if not exists(select 1 from org.organisations o join org.organisation_roles r on r.organisation_id=o.organisation_id where o.organisation_id=p_supplier_organisation_id and o.organisation_status='ACTIVE' and r.role_code='SUPPLIER' and r.role_status='ACTIVE') then raise exception 'An active supplier organisation is required'; end if;
 if not exists(select 1 from core.currencies where currency_code=p_currency_code and is_active) then raise exception 'Active quotation currency required'; end if;
 if p_rfq_id is not null and not exists(select 1 from procurement.supplier_request_for_quotations where rfq_id=p_rfq_id and currency_code=p_currency_code) then raise exception 'RFQ does not exist or currency does not match'; end if;
 v_fingerprint:=md5(concat_ws('|',p_supplier_quotation_number,p_supplier_organisation_id,p_rfq_id,p_currency_code,p_quotation_date,p_valid_until,coalesce(p_payment_terms,'{}'::jsonb)::text,coalesce(p_delivery_terms,'{}'::jsonb)::text,p_lines::text));
 perform pg_advisory_xact_lock(hashtextextended(p_idempotency_key::text,0));
 select * into v_existing from procurement.supplier_quotations where idempotency_key=p_idempotency_key;
 if found then
  if v_existing.request_fingerprint<>v_fingerprint then raise exception 'Quotation idempotency key reused with different data'; end if;
  return v_existing.supplier_quotation_id;
 end if;
 insert into procurement.supplier_quotations(supplier_quotation_id,supplier_quotation_number,supplier_organisation_id,rfq_id,currency_code,quotation_date,valid_until,quotation_status,payment_terms_snapshot,delivery_terms_snapshot,supplier_document_id,recorded_by,idempotency_key,request_fingerprint)
 values(v_id,btrim(p_supplier_quotation_number),p_supplier_organisation_id,p_rfq_id,p_currency_code,p_quotation_date,p_valid_until,'RECEIVED',coalesce(p_payment_terms,'{}'::jsonb),coalesce(p_delivery_terms,'{}'::jsonb),p_supplier_document_id,v_user,p_idempotency_key,v_fingerprint);
 for v_line in select value from jsonb_array_elements(p_lines) loop
  v_product:=(v_line->>'product_id')::uuid;v_variant:=nullif(v_line->>'product_variant_id','')::uuid;
  v_unit:=(v_line->>'unit_id')::uuid;v_qty:=(v_line->>'quoted_quantity')::numeric;v_price:=(v_line->>'unit_price')::numeric;
  v_tax:=coalesce((v_line->>'tax_amount')::numeric,0);v_freight:=coalesce((v_line->>'freight_amount')::numeric,0);
  v_lead:=nullif(v_line->>'estimated_lead_time_days','')::integer;
  if not exists(select 1 from catalog.products p where p.product_id=v_product and p.is_active) then raise exception 'Quoted product must be active'; end if;
  if not exists(select 1 from core.measurement_units u where u.unit_id=v_unit and u.is_active) then raise exception 'Quoted unit must be active'; end if;
  if v_qty is null or v_qty<=0 or v_price is null or v_price<0 or v_tax<0 or v_freight<0 or v_lead<0 then raise exception 'Quoted quantity, price, tax, freight or lead time is invalid'; end if;
  if v_variant is not null and not exists(select 1 from catalog.product_variants pv where pv.product_variant_id=v_variant and pv.product_id=v_product) then raise exception 'Product variant does not belong to selected product'; end if;
  v_no:=v_no+1;
  insert into procurement.supplier_quotation_lines(supplier_quotation_id,line_number,product_id,product_variant_id,quoted_quantity,unit_id,unit_price,tax_amount,freight_amount,estimated_lead_time_days,quality_specification_snapshot)
  values(v_id,v_no,v_product,v_variant,v_qty,v_unit,v_price,v_tax,v_freight,v_lead,coalesce(v_line->'quality_specification_snapshot','{}'::jsonb));
 end loop;
 return v_id;
end;$f$;

create or replace function public.evaluate_supplier_quotation(
 p_supplier_quotation_id uuid,p_price_score numeric,p_quality_score numeric,p_delivery_score numeric,
 p_compliance_score numeric,p_total_score numeric,p_recommendation varchar,p_evaluation_notes text
)
returns uuid language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_q procurement.supplier_quotations%rowtype;v_id uuid:=gen_random_uuid();v_total numeric;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.supplier_quotations.evaluate',null) then raise exception 'Supplier quotation evaluation permission required' using errcode='42501'; end if;
 select * into v_q from procurement.supplier_quotations where supplier_quotation_id=p_supplier_quotation_id for update;
 if not found or v_q.quotation_status not in ('RECEIVED','UNDER_EVALUATION','SHORTLISTED') then raise exception 'Quotation is not open for evaluation'; end if;
 if v_q.valid_until is not null and v_q.valid_until<current_date then raise exception 'Expired quotation cannot be evaluated'; end if;
 if p_recommendation is null or p_recommendation not in ('AWARD','SHORTLIST','REJECT','CLARIFICATION') or length(btrim(coalesce(p_evaluation_notes,'')))<5 then raise exception 'A valid recommendation and documented evaluation notes are required'; end if;
 if exists(select 1 from unnest(array[p_price_score,p_quality_score,p_delivery_score,p_compliance_score,p_total_score]) x where x is not null and (x<0 or x>100)) then raise exception 'Evaluation scores must be between 0 and 100'; end if;
 v_total:=coalesce(p_total_score,case when p_price_score is not null or p_quality_score is not null or p_delivery_score is not null or p_compliance_score is not null then round((coalesce(p_price_score,0)+coalesce(p_quality_score,0)+coalesce(p_delivery_score,0)+coalesce(p_compliance_score,0))/nullif((p_price_score is not null)::int+(p_quality_score is not null)::int+(p_delivery_score is not null)::int+(p_compliance_score is not null)::int,0),2) end);
 insert into procurement.supplier_quote_evaluations(evaluation_id,supplier_quotation_id,evaluated_by,price_score,quality_score,delivery_score,compliance_score,total_score,recommendation,evaluation_notes)
 values(v_id,p_supplier_quotation_id,v_user,p_price_score,p_quality_score,p_delivery_score,p_compliance_score,v_total,p_recommendation,btrim(p_evaluation_notes));
 update procurement.supplier_quotations set quotation_status=case when p_recommendation='REJECT' then 'REJECTED' when p_recommendation in ('SHORTLIST','AWARD') then 'SHORTLISTED' else 'UNDER_EVALUATION' end
 where supplier_quotation_id=p_supplier_quotation_id;
 return v_id;
end;$f$;

revoke all on function public.list_supplier_quotation_reference_data() from public,anon;
revoke all on function public.list_supplier_quotations_workspace() from public,anon;
revoke all on function public.create_supplier_quotation(uuid,varchar,uuid,uuid,varchar,date,date,jsonb,jsonb,uuid,jsonb) from public,anon;
revoke all on function public.evaluate_supplier_quotation(uuid,numeric,numeric,numeric,numeric,numeric,varchar,text) from public,anon;
grant execute on function public.list_supplier_quotation_reference_data() to authenticated;
grant execute on function public.list_supplier_quotations_workspace() to authenticated;
grant execute on function public.create_supplier_quotation(uuid,varchar,uuid,uuid,varchar,date,date,jsonb,jsonb,uuid,jsonb) to authenticated;
grant execute on function public.evaluate_supplier_quotation(uuid,numeric,numeric,numeric,numeric,numeric,varchar,text) to authenticated;
commit;