begin;
create or replace function procurement.refresh_goods_receipt_disposition_status(p_goods_receipt_id uuid)
returns varchar
language plpgsql
security definer
set search_path=''
as $function$
declare
 v_received numeric(20,6);
 v_inspected numeric(20,6);
 v_accepted numeric(20,6);
 v_status varchar;
begin
 select coalesce(sum(received_quantity),0) into v_received
 from procurement.goods_receipt_lines where goods_receipt_id=p_goods_receipt_id;
 if v_received<=0 then return null; end if;

 select coalesce(sum(il.inspected_quantity),0) into v_inspected
 from procurement.quality_inspection_lines il
 join procurement.quality_inspections qi on qi.quality_inspection_id=il.quality_inspection_id
 where qi.goods_receipt_id=p_goods_receipt_id
   and qi.inspection_status='REVIEWED' and qi.review_status='APPROVED';
 if v_inspected<v_received then return null; end if;

 if exists(
  select 1 from procurement.quality_inspection_lines il
  join procurement.quality_inspections qi on qi.quality_inspection_id=il.quality_inspection_id
  where qi.goods_receipt_id=p_goods_receipt_id
   and qi.inspection_status='REVIEWED' and qi.review_status='APPROVED'
   and (select coalesce(sum(d.disposition_quantity),0)
        from procurement.quality_dispositions d
        where d.inspection_line_id=il.inspection_line_id
          and d.disposition_status in ('AUTHORISED','APPLIED','REJECTED'))<>il.inspected_quantity
 ) then return null; end if;

 select coalesce(sum(d.disposition_quantity),0) into v_accepted
 from procurement.quality_inspection_lines il
 join procurement.quality_inspections qi on qi.quality_inspection_id=il.quality_inspection_id
 join procurement.quality_dispositions d on d.inspection_line_id=il.inspection_line_id
 where qi.goods_receipt_id=p_goods_receipt_id
  and qi.inspection_status='REVIEWED' and qi.review_status='APPROVED'
  and d.disposition_type='ACCEPT' and d.disposition_status in ('AUTHORISED','APPLIED');

 if v_accepted<=0 then
  v_status:='REJECTED';
 elsif v_accepted>=v_received then
  v_status:='ACCEPTED';
 elsif exists(
  select 1 from procurement.quality_inspection_lines il
  join procurement.quality_inspections qi on qi.quality_inspection_id=il.quality_inspection_id
  join procurement.quality_dispositions d on d.inspection_line_id=il.inspection_line_id
  where qi.goods_receipt_id=p_goods_receipt_id
   and d.disposition_type in ('REJECT','RETURN_TO_SUPPLIER','REWORK')
   and d.disposition_status in ('AUTHORISED','APPLIED')
 ) then
  v_status:='PARTIALLY_REJECTED';
 else
  v_status:='PARTIALLY_ACCEPTED';
 end if;

 update procurement.goods_receipts set receipt_status=v_status where goods_receipt_id=p_goods_receipt_id and receipt_status='RECEIVED';
 return v_status;
end;$function$;

create or replace function public.authorise_quality_disposition(
 p_quality_disposition_id uuid,p_decision text,p_note text
)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid(); v_d procurement.quality_dispositions%rowtype;
 v_line procurement.quality_inspection_lines%rowtype; v_q procurement.quality_inspections%rowtype; v_status varchar;
begin
 if v_user is null then raise exception 'Authentication required'; end if;
 if not exists(select 1 from public.current_user_permissions(null::uuid) where permission_code='procurement.quality.disposition') then raise exception 'Missing disposition authorisation permission'; end if;
 if p_decision not in ('AUTHORISE','REJECT') or length(btrim(coalesce(p_note,'')))<5 then raise exception 'Decision and note are required'; end if;
 select * into v_d from procurement.quality_dispositions where quality_disposition_id=p_quality_disposition_id for update;
 if not found or v_d.disposition_status<>'PENDING' then raise exception 'Disposition is not pending'; end if;
 if v_d.recommended_by=v_user then raise exception 'Recommender cannot authorise own disposition'; end if;
 update procurement.quality_dispositions set disposition_status=case when p_decision='AUTHORISE' then 'AUTHORISED' else 'REJECTED' end,
  authorised_by=case when p_decision='AUTHORISE' then v_user else null end,
  authorised_at=case when p_decision='AUTHORISE' then now() else null end,
  authorisation_note=btrim(p_note)
 where quality_disposition_id=p_quality_disposition_id;
 select * into v_line from procurement.quality_inspection_lines where inspection_line_id=v_d.inspection_line_id;
 select * into v_q from procurement.quality_inspections where quality_inspection_id=v_line.quality_inspection_id;
 v_status:=procurement.refresh_goods_receipt_disposition_status(v_q.goods_receipt_id);
 return jsonb_build_object('quality_disposition_id',p_quality_disposition_id,
  'status',case when p_decision='AUTHORISE' then 'AUTHORISED' else 'REJECTED' end,
  'receipt_status',v_status,'stock_changed',false);
end;$function$;

revoke all on function procurement.refresh_goods_receipt_disposition_status(uuid) from public,anon,authenticated;
revoke all on function public.authorise_quality_disposition(uuid,text,text) from public,anon;
grant execute on function public.authorise_quality_disposition(uuid,text,text) to authenticated;
comment on function procurement.refresh_goods_receipt_disposition_status(uuid) is 'Internal status synchronisation: marks a goods receipt bill-eligible only after all received quantities are inspected, independently reviewed and fully disposition-authorised.';
comment on function public.authorise_quality_disposition(uuid,text,text) is 'Independently authorises or rejects a quality disposition and refreshes the goods receipt completion status; does not post stock.';
commit;