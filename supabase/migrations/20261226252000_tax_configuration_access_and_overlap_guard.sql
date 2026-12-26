begin;
create or replace function public.list_tax_configuration_requests()
returns jsonb language plpgsql stable security definer set search_path=''
as $f$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not (public.has_permission('system.settings.tax.read',null)
  or public.has_permission('system.settings.tax.propose',null)
  or public.has_permission('system.settings.tax.approve',null)
  or public.has_permission('system.settings.tax.apply',null)) then
  raise exception 'Tax settings permission required' using errcode='42501';
 end if;
 return coalesce((select jsonb_agg(jsonb_build_object(
  'tax_configuration_request_id',r.tax_configuration_request_id,'request_number',r.request_number,
  'request_type',r.request_type,'tax_code_id',r.tax_code_id,'tax_code',coalesce(r.proposed_tax_code,c.tax_code),
  'tax_name',coalesce(r.proposed_tax_name,c.tax_name),'country_id',coalesce(r.country_id,c.country_id),
  'tax_category',coalesce(r.tax_category,c.tax_category),'calculation_method',coalesce(r.calculation_method,c.calculation_method),
  'rate_value',r.rate_value,'rate_basis',r.rate_basis,'effective_from',r.effective_from,'effective_to',r.effective_to,
  'legal_reference',r.legal_reference,'approval_reference',r.approval_reference,'request_status',r.request_status,
  'requested_by',r.requested_by,'requested_at',r.requested_at,'decided_by',r.decided_by,'decided_at',r.decided_at,
  'decision_note',r.decision_note,'applied_by',r.applied_by,'applied_at',r.applied_at
 ) order by r.requested_at desc) from core.tax_configuration_requests r left join core.tax_codes c on c.tax_code_id=r.tax_code_id),'[]'::jsonb);
end;$f$;

create or replace function public.apply_tax_configuration_request(p_tax_configuration_request_id uuid)
returns uuid language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_req core.tax_configuration_requests%rowtype;v_code uuid;v_rate uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('system.settings.tax.apply',null) then raise exception 'Tax configuration apply permission required' using errcode='42501'; end if;
 select * into v_req from core.tax_configuration_requests where tax_configuration_request_id=p_tax_configuration_request_id for update;
 if not found or v_req.request_status<>'APPROVED' then raise exception 'Only approved tax configuration requests can be applied'; end if;
 if v_req.requested_by=v_user then raise exception 'Requester cannot apply their own tax configuration'; end if;
 if v_req.decided_by=v_user then raise exception 'Approver cannot apply the same tax configuration'; end if;
 if v_req.request_type='CREATE_CODE_RATE' then
  if exists(select 1 from core.tax_codes where tax_code=v_req.proposed_tax_code) then raise exception 'Proposed tax code already exists'; end if;
  insert into core.tax_codes(tax_code,tax_name,country_id,tax_category,calculation_method,description,is_active)
  values(v_req.proposed_tax_code,v_req.proposed_tax_name,v_req.country_id,v_req.tax_category,v_req.calculation_method,v_req.description,true)
  returning tax_code_id into v_code;
 else
  v_code:=v_req.tax_code_id;
 end if;
 if exists(select 1 from core.tax_rates t where t.tax_code_id=v_code and t.is_active
  and t.effective_from<=coalesce(v_req.effective_to,'infinity'::date)
  and coalesce(t.effective_to,'infinity'::date)>=v_req.effective_from) then
  raise exception 'The proposed effective period overlaps an existing active tax rate for this code';
 end if;
 insert into core.tax_rates(tax_code_id,rate_value,effective_from,effective_to,legal_reference,approval_reference,is_active,created_by,rate_basis)
 values(v_code,v_req.rate_value,v_req.effective_from,v_req.effective_to,v_req.legal_reference,v_req.approval_reference,true,v_user,v_req.rate_basis)
 returning tax_rate_id into v_rate;
 update core.tax_configuration_requests set request_status='APPLIED',applied_by=v_user,applied_at=now(),created_tax_code_id=v_code,created_tax_rate_id=v_rate
 where tax_configuration_request_id=p_tax_configuration_request_id;
 return v_rate;
end;$f$;
revoke all on function public.list_tax_configuration_requests() from public,anon;
revoke all on function public.apply_tax_configuration_request(uuid) from public,anon;
grant execute on function public.list_tax_configuration_requests() to authenticated;
grant execute on function public.apply_tax_configuration_request(uuid) to authenticated;
commit;