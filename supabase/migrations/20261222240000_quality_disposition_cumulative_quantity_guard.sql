create or replace function public.recommend_quality_disposition(p_inspection_line_id uuid,p_disposition_type text,p_quantity numeric,p_reason text)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_line procurement.quality_inspection_lines%rowtype; v_q procurement.quality_inspections%rowtype; v_cap numeric; v_used numeric; v_total numeric; v_id uuid;
begin
 if v_user is null then raise exception 'Authentication required'; end if;
 if not exists(select 1 from public.current_user_permissions(null::uuid) where permission_code='procurement.quality.recommend') then raise exception 'Missing disposition recommendation permission'; end if;
 if p_disposition_type not in ('ACCEPT','CONDITIONAL_ACCEPT','REJECT','QUARANTINE','RETURN_TO_SUPPLIER','REWORK') or p_quantity is null or p_quantity<=0 or length(btrim(coalesce(p_reason,'')))<5 then raise exception 'Disposition, positive quantity and reason are required'; end if;
 select * into v_line from procurement.quality_inspection_lines where inspection_line_id=p_inspection_line_id for update;
 if not found then raise exception 'Inspection line not found'; end if;
 select * into v_q from procurement.quality_inspections where quality_inspection_id=v_line.quality_inspection_id;
 if v_q.inspection_status<>'REVIEWED' or v_q.review_status<>'APPROVED' then raise exception 'Inspection must pass independent review first'; end if;
 if v_q.inspector_id=v_user or v_q.submitted_by=v_user or v_q.reviewed_by=v_user then raise exception 'Inspection participants cannot recommend disposition'; end if;
 v_cap:=case p_disposition_type when 'ACCEPT' then v_line.accepted_quantity when 'CONDITIONAL_ACCEPT' then v_line.conditionally_accepted_quantity when 'REJECT' then v_line.rejected_quantity when 'QUARANTINE' then v_line.quarantined_quantity else v_line.rejected_quantity+v_line.quarantined_quantity end;
 select coalesce(sum(disposition_quantity),0),coalesce(sum(disposition_quantity) filter(where disposition_type=p_disposition_type),0)
 into v_total,v_used from procurement.quality_dispositions where inspection_line_id=p_inspection_line_id and disposition_status<>'CANCELLED';
 if v_used+p_quantity>v_cap or v_total+p_quantity>v_line.inspected_quantity then raise exception 'Disposition quantity exceeds the remaining inspected result quantity'; end if;
 insert into procurement.quality_dispositions(inspection_line_id,disposition_type,disposition_quantity,disposition_reason,recommended_by)
 values(p_inspection_line_id,p_disposition_type,p_quantity,btrim(p_reason)) returning quality_disposition_id into v_id;
 return v_id;
end; $$;
