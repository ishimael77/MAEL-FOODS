create or replace function public.list_quality_workspace()
returns jsonb language sql security definer set search_path=''
as $$
 select case when auth.uid() is not null and exists(select 1 from public.current_user_permissions(null::uuid)
  where permission_code in ('procurement.quality.read','procurement.quality.inspect','procurement.quality.recommend','procurement.quality.disposition'))
 then jsonb_build_object(
 'receipts',(select coalesce(jsonb_agg(jsonb_build_object('goods_receipt_id',r.goods_receipt_id,'goods_receipt_number',r.goods_receipt_number,'received_at',r.received_at,'warehouse_name',r.receiving_site_snapshot->>'warehouse_name',
 'lines',(select coalesce(jsonb_agg(jsonb_build_object('goods_receipt_line_id',l.goods_receipt_line_id,'description',l.description_snapshot,'received_quantity',l.received_quantity,'inspected_quantity',coalesce((select sum(il.inspected_quantity) from procurement.quality_inspection_lines il join procurement.quality_inspections qi using(quality_inspection_id) where il.goods_receipt_line_id=l.goods_receipt_line_id and qi.inspection_status<>'CANCELLED'),0))),'[]'::jsonb) from procurement.goods_receipt_lines l where l.goods_receipt_id=r.goods_receipt_id))),'[]'::jsonb) from procurement.goods_receipts r where r.receipt_status='RECEIVED'),
 'inspections',(select coalesce(jsonb_agg(jsonb_build_object('quality_inspection_id',q.quality_inspection_id,'inspection_number',q.inspection_number,'goods_receipt_id',q.goods_receipt_id,'inspection_status',q.inspection_status,'review_status',q.review_status,'inspector_id',q.inspector_id,'submitted_by',q.submitted_by,'reviewed_by',q.reviewed_by,
 'lines',(select coalesce(jsonb_agg(jsonb_build_object('inspection_line_id',il.inspection_line_id,'goods_receipt_line_id',il.goods_receipt_line_id,'inspected_quantity',il.inspected_quantity,'accepted_quantity',il.accepted_quantity,'conditionally_accepted_quantity',il.conditionally_accepted_quantity,'rejected_quantity',il.rejected_quantity,'quarantined_quantity',il.quarantined_quantity,'quality_result',il.quality_result,'observations',il.observations,
 'dispositions',(select coalesce(jsonb_agg(jsonb_build_object('quality_disposition_id',d.quality_disposition_id,'disposition_type',d.disposition_type,'disposition_quantity',d.disposition_quantity,'disposition_reason',d.disposition_reason,'disposition_status',d.disposition_status,'recommended_by',d.recommended_by,'authorised_by',d.authorised_by,'authorisation_note',d.authorisation_note)),'[]'::jsonb) from procurement.quality_dispositions d where d.inspection_line_id=il.inspection_line_id)
 )),'[]'::jsonb) from procurement.quality_inspection_lines il where il.quality_inspection_id=q.quality_inspection_id)
 )),'[]'::jsonb) from procurement.quality_inspections q)
 ) else null end;
$$;
create or replace function public.create_quality_inspection(p_goods_receipt_id uuid,p_inspector_id uuid,p_lines jsonb,p_observations text default null)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_receipt procurement.goods_receipts%rowtype; v_id uuid:=gen_random_uuid(); v_no text; v_item jsonb; v_line procurement.goods_receipt_lines%rowtype; v_qty numeric; v_prior numeric; v_n int:=0;
begin
 if v_user is null then raise exception 'Authentication required'; end if;
 if not exists(select 1 from public.current_user_permissions(null::uuid) where permission_code='procurement.quality.inspect') then raise exception 'Missing quality inspection permission'; end if;
 if p_inspector_id is null or p_inspector_id=v_user then raise exception 'Inspector and submitting officer must be different people'; end if;
 if jsonb_typeof(p_lines)<>'array' or jsonb_array_length(p_lines)=0 then raise exception 'At least one receipt line is required'; end if;
 select * into v_receipt from procurement.goods_receipts where goods_receipt_id=p_goods_receipt_id for update;
 if not found or v_receipt.receipt_status<>'RECEIVED' then raise exception 'Only recorded goods receipts can be inspected'; end if;
 v_no:='QI-'||to_char(clock_timestamp(),'YYYYMMDD')||'-'||upper(substr(replace(v_id::text,'-',''),1,8));
 insert into procurement.quality_inspections(quality_inspection_id,inspection_number,goods_receipt_id,inspection_status,inspection_type,inspected_at,inspector_id,submitted_at,submitted_by,review_status)
 values(v_id,v_no,p_goods_receipt_id,'SUBMITTED','RECEIVING',now(),p_inspector_id,now(),v_user,'PENDING_REVIEW');
 for v_item in select value from jsonb_array_elements(p_lines) loop
  v_n:=v_n+1;
  select * into v_line from procurement.goods_receipt_lines where goods_receipt_line_id=(v_item->>'goods_receipt_line_id')::uuid and goods_receipt_id=p_goods_receipt_id for update;
  if not found then raise exception 'Inspection line does not belong to receipt'; end if;
  v_qty:=(v_item->>'inspected_quantity')::numeric;
  if v_qty is null or v_qty<=0 then raise exception 'Inspected quantity must be positive'; end if;
  select coalesce(sum(il.inspected_quantity),0) into v_prior from procurement.quality_inspection_lines il join procurement.quality_inspections qi using(quality_inspection_id) where il.goods_receipt_line_id=v_line.goods_receipt_line_id and qi.inspection_status<>'CANCELLED';
  if v_prior+v_qty>v_line.received_quantity then raise exception 'Cumulative inspected quantity exceeds received quantity'; end if;
  insert into procurement.quality_inspection_lines(quality_inspection_id,goods_receipt_line_id,inspected_quantity,accepted_quantity,conditionally_accepted_quantity,rejected_quantity,quarantined_quantity,quality_result,inspection_criteria_snapshot,observations)
  values(v_id,v_line.goods_receipt_line_id,v_qty,coalesce((v_item->>'accepted_quantity')::numeric,0),coalesce((v_item->>'conditionally_accepted_quantity')::numeric,0),coalesce((v_item->>'rejected_quantity')::numeric,0),coalesce((v_item->>'quarantined_quantity')::numeric,0),coalesce(nullif(v_item->>'quality_result',''),'PENDING'),coalesce(v_item->'criteria','{}'::jsonb),nullif(btrim(v_item->>'observations'),''));
 end loop;
 return jsonb_build_object('quality_inspection_id',v_id,'inspection_number',v_no,'line_count',v_n);
end; $$;
create or replace function public.review_quality_inspection(p_quality_inspection_id uuid,p_decision text,p_review_notes text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_q procurement.quality_inspections%rowtype;
begin
 if v_user is null then raise exception 'Authentication required'; end if;
 if not exists(select 1 from public.current_user_permissions(null::uuid) where permission_code='procurement.quality.read') then raise exception 'Missing quality review permission'; end if;
 if p_decision not in ('APPROVED','RETURNED_FOR_REWORK') or length(btrim(coalesce(p_review_notes,'')))<5 then raise exception 'Review decision and reason are required'; end if;
 select * into v_q from procurement.quality_inspections where quality_inspection_id=p_quality_inspection_id for update;
 if not found or v_q.inspection_status<>'SUBMITTED' or v_q.review_status<>'PENDING_REVIEW' then raise exception 'Inspection is not awaiting review'; end if;
 if v_q.inspector_id=v_user or v_q.submitted_by=v_user then raise exception 'Inspection participants cannot review their own inspection'; end if;
 update procurement.quality_inspections set review_status=p_decision,inspection_status=case when p_decision='APPROVED' then 'REVIEWED' else 'IN_PROGRESS' end,reviewed_at=now(),reviewed_by=v_user,review_notes=btrim(p_review_notes) where quality_inspection_id=p_quality_inspection_id;
 return jsonb_build_object('quality_inspection_id',p_quality_inspection_id,'review_status',p_decision);
end; $$;
create or replace function public.recommend_quality_disposition(p_inspection_line_id uuid,p_disposition_type text,p_quantity numeric,p_reason text)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_line procurement.quality_inspection_lines%rowtype; v_q procurement.quality_inspections%rowtype; v_cap numeric; v_used numeric; v_id uuid;
begin
 if v_user is null then raise exception 'Authentication required'; end if;
 if not exists(select 1 from public.current_user_permissions(null::uuid) where permission_code='procurement.quality.recommend') then raise exception 'Missing disposition recommendation permission'; end if;
 if p_disposition_type not in ('ACCEPT','CONDITIONAL_ACCEPT','REJECT','QUARANTINE','RETURN_TO_SUPPLIER','REWORK') or p_quantity is null or p_quantity<=0 or length(btrim(coalesce(p_reason,'')))<5 then raise exception 'Disposition, positive quantity and reason are required'; end if;
 select * into v_line from procurement.quality_inspection_lines where inspection_line_id=p_inspection_line_id for update;
 if not found then raise exception 'Inspection line not found'; end if;
 select * into v_q from procurement.quality_inspections where quality_inspection_id=v_line.quality_inspection_id;
 if v_q.inspection_status<>'REVIEWED' or v_q.review_status<>'APPROVED' then raise exception 'Inspection must pass independent review first'; end if;
 if v_q.inspector_id=v_user or v_q.submitted_by=v_user or v_q.reviewed_by=v_user then raise exception 'Inspection participants cannot recommend disposition'; end if;
 v_cap:=case p_disposition_type when 'ACCEPT' then v_line.accepted_quantity when 'CONDITIONAL_ACCEPT' then v_line.conditionally_accepted_quantity when 'REJECT' then v_line.rejected_quantity when 'QUARANTINE' then v_line.quarantined_quantity else v_line.inspected_quantity end;
 select coalesce(sum(disposition_quantity),0) into v_used from procurement.quality_dispositions where inspection_line_id=p_inspection_line_id and disposition_type=p_disposition_type and disposition_status<>'CANCELLED';
 if v_used+p_quantity>v_cap then raise exception 'Disposition exceeds inspected result quantity'; end if;
 insert into procurement.quality_dispositions(inspection_line_id,disposition_type,disposition_quantity,disposition_reason,recommended_by) values(p_inspection_line_id,p_disposition_type,p_quantity,btrim(p_reason)) returning quality_disposition_id into v_id;
 return v_id;
end; $$;
create or replace function public.authorise_quality_disposition(p_quality_disposition_id uuid,p_decision text,p_note text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_d procurement.quality_dispositions%rowtype;
begin
 if v_user is null then raise exception 'Authentication required'; end if;
 if not exists(select 1 from public.current_user_permissions(null::uuid) where permission_code='procurement.quality.disposition') then raise exception 'Missing disposition authorisation permission'; end if;
 if p_decision not in ('AUTHORISE','REJECT') or length(btrim(coalesce(p_note,'')))<5 then raise exception 'Decision and note are required'; end if;
 select * into v_d from procurement.quality_dispositions where quality_disposition_id=p_quality_disposition_id for update;
 if not found or v_d.disposition_status<>'PENDING' then raise exception 'Disposition is not pending'; end if;
 if v_d.recommended_by=v_user then raise exception 'Recommender cannot authorise own disposition'; end if;
 update procurement.quality_dispositions set disposition_status=case when p_decision='AUTHORISE' then 'AUTHORISED' else 'REJECTED' end,authorised_by=case when p_decision='AUTHORISE' then v_user else null end,authorised_at=case when p_decision='AUTHORISE' then now() else null end,authorisation_note=btrim(p_note) where quality_disposition_id=p_quality_disposition_id;
 return jsonb_build_object('quality_disposition_id',p_quality_disposition_id,'status',case when p_decision='AUTHORISE' then 'AUTHORISED' else 'REJECTED' end,'stock_changed',false);
end; $$;
revoke all on function public.list_quality_workspace() from public,anon;
revoke all on function public.create_quality_inspection(uuid,uuid,jsonb,text) from public,anon;
revoke all on function public.review_quality_inspection(uuid,text,text) from public,anon;
revoke all on function public.recommend_quality_disposition(uuid,text,numeric,text) from public,anon;
revoke all on function public.authorise_quality_disposition(uuid,text,text) from public,anon;
grant execute on function public.list_quality_workspace() to authenticated;
grant execute on function public.create_quality_inspection(uuid,uuid,jsonb,text) to authenticated;
grant execute on function public.review_quality_inspection(uuid,text,text) to authenticated;
grant execute on function public.recommend_quality_disposition(uuid,text,numeric,text) to authenticated;
grant execute on function public.authorise_quality_disposition(uuid,text,text) to authenticated;