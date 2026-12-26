begin;
create or replace function public.submit_supplier_payment_for_approval(p_supplier_payment_id uuid)
returns uuid language plpgsql security definer set search_path=''
as $f$
declare v_p finance.supplier_payments%rowtype;v_policy governance.doa_policy_versions%rowtype;v_request uuid;v_max_step integer;v_step integer;v_matches integer;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('finance.supplier_payments.submit',null) then raise exception 'Supplier payment submit permission required' using errcode='42501'; end if;
 select * into v_p from finance.supplier_payments where supplier_payment_id=p_supplier_payment_id for update;
 if not found or v_p.payment_status<>'RECORDED' then raise exception 'Only recorded supplier payments can be submitted'; end if;
 select * into v_policy from governance.doa_policy_versions
 where policy_code='FINANCE_DOA' and policy_status='ACTIVE' and effective_from<=current_date
 and (effective_to is null or effective_to>=current_date) order by version_number desc limit 1;
 if not found then raise exception 'No active Board-approved FINANCE_DOA policy exists; configure and activate Finance DoA first'; end if;
 select max(step_number) into v_max_step from governance.doa_approval_thresholds t
 where t.policy_version_id=v_policy.policy_version_id and t.transaction_type='SUPPLIER_PAYMENT'
 and t.currency_code=v_p.currency_code and t.is_active
 and v_p.payment_amount>=t.minimum_amount and (t.maximum_amount is null or v_p.payment_amount<=t.maximum_amount);
 if v_max_step is null then raise exception 'No Finance DoA threshold covers this payment amount and currency'; end if;
 for v_step in 1..v_max_step loop
  select count(*) into v_matches from governance.doa_approval_thresholds t
  where t.policy_version_id=v_policy.policy_version_id and t.transaction_type='SUPPLIER_PAYMENT'
   and t.currency_code=v_p.currency_code and t.step_number=v_step and t.is_active
   and v_p.payment_amount>=t.minimum_amount and (t.maximum_amount is null or v_p.payment_amount<=t.maximum_amount);
  if v_matches<>1 then raise exception 'Finance DoA must define exactly one matching threshold at approval step %',v_step; end if;
 end loop;
 insert into governance.approval_requests(transaction_type,transaction_id,amount,currency_code,policy_version_id,requested_by,request_status,current_step)
 values('SUPPLIER_PAYMENT',p_supplier_payment_id,v_p.payment_amount,v_p.currency_code,v_policy.policy_version_id,auth.uid(),'PENDING',1)
 on conflict(transaction_type,transaction_id) do nothing
 returning approval_request_id into v_request;
 if v_request is null then raise exception 'An approval request already exists for this payment. Rejected payments must be recreated as a new request.'; end if;
 update finance.supplier_payments set payment_status='PENDING_APPROVAL' where supplier_payment_id=p_supplier_payment_id;
 insert into finance.supplier_payment_events(supplier_payment_id,event_type,event_data,actor_id)
 values(p_supplier_payment_id,'SUBMITTED_FOR_APPROVAL',jsonb_build_object('approval_request_id',v_request),auth.uid());
 return v_request;
end;$f$;
revoke all on function public.submit_supplier_payment_for_approval(uuid) from public,anon;
grant execute on function public.submit_supplier_payment_for_approval(uuid) to authenticated;
commit;