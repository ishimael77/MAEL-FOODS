begin;
insert into identity.permissions(permission_code,permission_name,domain_code,resource_code,action_code,permission_description,is_sensitive)
values
('procurement.supplier_quotations.read','View supplier quotations','PROCUREMENT','SUPPLIER_QUOTATIONS','READ','View supplier quotations and evaluation history.',false),
('procurement.supplier_quotations.evaluate','Evaluate supplier quotations','PROCUREMENT','SUPPLIER_QUOTATIONS','EVALUATE','Record a documented commercial and technical evaluation of a supplier quotation.',true)
on conflict(permission_code) do update set permission_name=excluded.permission_name,permission_description=excluded.permission_description,is_active=true,is_sensitive=excluded.is_sensitive;

create or replace function public.list_supplier_quotations_workspace()
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_result jsonb;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.supplier_quotations.read',null) then
  raise exception 'You do not have permission to view supplier quotations' using errcode='42501';
 end if;
 select jsonb_build_object('quotations',coalesce((
  select jsonb_agg(jsonb_build_object(
   'supplier_quotation_id',q.supplier_quotation_id,'supplier_quotation_number',q.supplier_quotation_number,
   'supplier_organisation_id',q.supplier_organisation_id,'supplier_name',coalesce(o.trading_name,o.legal_name),
   'currency_code',q.currency_code,'quotation_date',q.quotation_date,'valid_until',q.valid_until,
   'quotation_status',q.quotation_status,'received_at',q.received_at,'recorded_by',q.recorded_by,
   'lines',coalesce((select jsonb_agg(jsonb_build_object(
    'supplier_quotation_line_id',l.supplier_quotation_line_id,'line_number',l.line_number,
    'product_id',l.product_id,'product_name',p.product_name,'quoted_quantity',l.quoted_quantity,
    'unit_id',l.unit_id,'unit_name',u.unit_name,'unit_price',l.unit_price,
    'tax_amount',l.tax_amount,'freight_amount',l.freight_amount,
    'estimated_lead_time_days',l.estimated_lead_time_days
   ) order by l.line_number) from procurement.supplier_quotation_lines l
    join catalog.products p on p.product_id=l.product_id
    join core.measurement_units u on u.unit_id=l.unit_id
    where l.supplier_quotation_id=q.supplier_quotation_id),'[]'::jsonb),
   'evaluations',coalesce((select jsonb_agg(jsonb_build_object(
    'evaluation_id',e.evaluation_id,'evaluated_by',e.evaluated_by,'evaluated_at',e.evaluated_at,
    'price_score',e.price_score,'quality_score',e.quality_score,'delivery_score',e.delivery_score,
    'compliance_score',e.compliance_score,'total_score',e.total_score,
    'recommendation',e.recommendation,'evaluation_notes',e.evaluation_notes
   ) order by e.evaluated_at desc) from procurement.supplier_quote_evaluations e
    where e.supplier_quotation_id=q.supplier_quotation_id),'[]'::jsonb)
  ) order by q.quotation_date desc,q.received_at desc)
  from procurement.supplier_quotations q join org.organisations o on o.organisation_id=q.supplier_organisation_id
 ),'[]'::jsonb)) into v_result;
 return v_result;
end;$function$;

create or replace function public.evaluate_supplier_quotation(
 p_supplier_quotation_id uuid,
 p_price_score numeric,
 p_quality_score numeric,
 p_delivery_score numeric,
 p_compliance_score numeric,
 p_total_score numeric,
 p_recommendation varchar,
 p_evaluation_notes text
)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_id uuid;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.supplier_quotations.evaluate',null) then
  raise exception 'You do not have permission to evaluate supplier quotations' using errcode='42501';
 end if;
 if p_price_score is not null and (p_price_score<0 or p_price_score>100)
  or p_quality_score is not null and (p_quality_score<0 or p_quality_score>100)
  or p_delivery_score is not null and (p_delivery_score<0 or p_delivery_score>100)
  or p_compliance_score is not null and (p_compliance_score<0 or p_compliance_score>100)
  or p_total_score is not null and (p_total_score<0 or p_total_score>100) then
  raise exception 'Evaluation scores must be between 0 and 100';
 end if;
 if p_recommendation not in ('AWARD','SHORTLIST','REJECT','CLARIFICATION') then
  raise exception 'Invalid supplier quotation recommendation';
 end if;
 if nullif(btrim(p_evaluation_notes),'') is null then raise exception 'Evaluation notes are required'; end if;
 if not exists(select 1 from procurement.supplier_quotations q where q.supplier_quotation_id=p_supplier_quotation_id and q.quotation_status='RECEIVED' and (q.valid_until is null or q.valid_until>=current_date)) then
  raise exception 'Only received, currently valid supplier quotations may be evaluated';
 end if;
 insert into procurement.supplier_quote_evaluations(
  supplier_quotation_id,evaluated_by,price_score,quality_score,delivery_score,
  compliance_score,total_score,recommendation,evaluation_notes
 ) values (
  p_supplier_quotation_id,auth.uid(),p_price_score,p_quality_score,p_delivery_score,
  p_compliance_score,p_total_score,p_recommendation,btrim(p_evaluation_notes)
 ) returning evaluation_id into v_id;
 return v_id;
end;$function$;

revoke all on function public.list_supplier_quotations_workspace() from public,anon;
revoke all on function public.evaluate_supplier_quotation(uuid,numeric,numeric,numeric,numeric,numeric,varchar,text) from public,anon;
grant execute on function public.list_supplier_quotations_workspace() to authenticated;
grant execute on function public.evaluate_supplier_quotation(uuid,numeric,numeric,numeric,numeric,numeric,varchar,text) to authenticated;
comment on function public.list_supplier_quotations_workspace() is 'Permission-scoped supplier quotation register with line and evaluation history.';
comment on function public.evaluate_supplier_quotation(uuid,numeric,numeric,numeric,numeric,numeric,varchar,text) is 'Records a documented supplier quotation evaluation; recommendation is advisory and does not award a contract or create a purchase order.';
commit;