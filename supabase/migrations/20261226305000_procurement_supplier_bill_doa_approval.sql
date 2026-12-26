begin;

-- Users assigned to DoA approval roles must be able to read the supplier bill
-- register they are expected to approve. This changes role templates only;
-- it does not assign any roles to employees.
insert into identity.role_permissions(role_id,permission_id)
select approver.role_id,bill_read.permission_id
from identity.roles approver
join identity.role_permissions decision_grant on decision_grant.role_id=approver.role_id
join identity.permissions decision_permission on decision_permission.permission_id=decision_grant.permission_id
cross join identity.permissions bill_read
where decision_permission.permission_code='governance.approvals.decide'
  and decision_permission.is_active
  and bill_read.permission_code='procurement.supplier_bills.read'
  and bill_read.is_active
on conflict do nothing;

-- Supplier bills follow the active Board-approved Procurement DoA.
-- No monetary thresholds or role assignments are seeded by this migration.
create or replace function public.submit_supplier_bill_for_approval(p_supplier_bill_id uuid)
returns uuid language plpgsql security definer set search_path=''
as $f$
declare
 v_bill procurement.supplier_bills%rowtype;
 v_policy governance.doa_policy_versions%rowtype;
 v_request uuid;
 v_max_step integer;
 v_step integer;
 v_matches integer;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.supplier_bills.submit',null) then raise exception 'Supplier bill submit permission required' using errcode='42501'; end if;
 select * into v_bill from procurement.supplier_bills where supplier_bill_id=p_supplier_bill_id for update;
 if not found or v_bill.bill_status<>'DRAFT' then raise exception 'Only draft supplier bills can be submitted'; end if;
 if v_bill.bill_total is null or v_bill.bill_total<=0 then raise exception 'Supplier bill total must be positive'; end if;

 select * into v_policy from governance.doa_policy_versions
 where policy_code='PROCUREMENT_DOA' and policy_status='ACTIVE'
   and effective_from<=current_date and (effective_to is null or effective_to>=current_date)
 order by version_number desc limit 1;
 if not found then raise exception 'No active Board-approved PROCUREMENT_DOA policy exists; configure and activate Procurement DoA first'; end if;

 select max(t.step_number) into v_max_step from governance.doa_approval_thresholds t
 where t.policy_version_id=v_policy.policy_version_id and t.transaction_type='SUPPLIER_BILL'
   and t.currency_code=v_bill.currency_code and t.is_active
   and v_bill.bill_total>=t.minimum_amount and (t.maximum_amount is null or v_bill.bill_total<=t.maximum_amount);
 if v_max_step is null then raise exception 'No Procurement DoA threshold covers this supplier bill amount and currency'; end if;
 for v_step in 1..v_max_step loop
  select count(*) into v_matches from governance.doa_approval_thresholds t
  where t.policy_version_id=v_policy.policy_version_id and t.transaction_type='SUPPLIER_BILL'
   and t.currency_code=v_bill.currency_code and t.step_number=v_step and t.is_active
   and v_bill.bill_total>=t.minimum_amount and (t.maximum_amount is null or v_bill.bill_total<=t.maximum_amount);
  if v_matches<>1 then raise exception 'Procurement DoA must define exactly one matching supplier bill threshold at step %',v_step; end if;
 end loop;

 insert into governance.approval_requests(transaction_type,transaction_id,amount,currency_code,policy_version_id,requested_by,request_status,current_step)
 values('SUPPLIER_BILL',p_supplier_bill_id,v_bill.bill_total,v_bill.currency_code,v_policy.policy_version_id,auth.uid(),'PENDING',1)
 on conflict(transaction_type,transaction_id) do update
 set amount=excluded.amount,currency_code=excluded.currency_code,policy_version_id=excluded.policy_version_id,
     requested_by=excluded.requested_by,request_status='PENDING',current_step=1,updated_at=now()
 where governance.approval_requests.request_status in ('REJECTED','CANCELLED')
 returning approval_request_id into v_request;
 if v_request is null then raise exception 'A pending or already-approved request exists for this supplier bill'; end if;

 -- Existing submission routine performs the receipt/price/quantity validations.
 perform procurement.submit_supplier_bill(p_supplier_bill_id,auth.uid());
 insert into procurement.supplier_bill_events(supplier_bill_id,event_type,event_data,actor_id)
 values(p_supplier_bill_id,'SUBMITTED_FOR_DOA_APPROVAL',jsonb_build_object('approval_request_id',v_request,'policy_version_id',v_policy.policy_version_id),auth.uid());
 return v_request;
end;$f$;

create or replace function public.decide_supplier_bill_approval(
 p_approval_request_id uuid,p_decision text,p_reason text
)
returns void language plpgsql security definer set search_path=''
as $f$
declare
 v_request governance.approval_requests%rowtype;
 v_threshold governance.doa_approval_thresholds%rowtype;
 v_bill procurement.supplier_bills%rowtype;
 v_approvals integer;
 v_next_step integer;
 v_scope text;
 v_org uuid;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('governance.approvals.decide',null) then raise exception 'Approval decision permission required' using errcode='42501'; end if;
 if p_decision not in ('APPROVE','REJECT') or nullif(btrim(p_reason),'') is null then raise exception 'A decision and reason are required'; end if;

 select * into v_request from governance.approval_requests where approval_request_id=p_approval_request_id for update;
 if not found or v_request.request_status<>'PENDING' or v_request.transaction_type<>'SUPPLIER_BILL' then
  raise exception 'Pending supplier bill approval request not found';
 end if;
 if v_request.requested_by=auth.uid() then raise exception 'Maker-checker: bill submitter cannot approve or reject own bill' using errcode='42501'; end if;
 if exists(select 1 from governance.approval_events e where e.approval_request_id=p_approval_request_id and e.actor_user_id=auth.uid()) then
  raise exception 'The same user cannot approve multiple steps of one supplier bill' using errcode='42501';
 end if;

 select * into v_bill from procurement.supplier_bills where supplier_bill_id=v_request.transaction_id for update;
 if not found or v_bill.bill_status<>'SUBMITTED' or v_bill.currency_code<>v_request.currency_code or v_bill.bill_total<>v_request.amount then
  raise exception 'Supplier bill no longer matches the submitted approval snapshot';
 end if;

 select * into v_threshold from governance.doa_approval_thresholds t
 where t.policy_version_id=v_request.policy_version_id and t.transaction_type='SUPPLIER_BILL'
  and t.currency_code=v_request.currency_code and t.step_number=v_request.current_step and t.is_active
  and v_request.amount>=t.minimum_amount and (t.maximum_amount is null or v_request.amount<=t.maximum_amount);
 if not found then raise exception 'No active DoA threshold covers this bill at the current approval step'; end if;

 select r.scope_type into v_scope from identity.roles r where r.role_id=v_threshold.approver_role_id and r.is_active;
 if v_scope is null then raise exception 'Configured approver role is not active'; end if;
 if not exists(
  select 1 from identity.role_permissions rp join identity.permissions p on p.permission_id=rp.permission_id and p.is_active
  where rp.role_id=v_threshold.approver_role_id and p.permission_code='governance.approvals.decide'
 ) then raise exception 'Configured approver role does not have approval decision permission' using errcode='42501'; end if;

 select o.organisation_id into v_org from org.organisations o where o.organisation_code='MAEL-HQ' limit 1;
 if not exists(
  select 1 from identity.user_roles ur
  join identity.profiles pr on pr.user_id=ur.user_id and pr.profile_status='ACTIVE'
  where ur.user_id=auth.uid() and ur.role_id=v_threshold.approver_role_id
   and ur.revoked_at is null and ur.effective_from<=now() and (ur.effective_to is null or ur.effective_to>now())
   and ((v_scope='SYSTEM' and ur.organisation_id is null)
    or (v_scope='ORGANISATION' and ur.organisation_id=v_org and exists(
      select 1 from org.organisation_memberships m where m.user_id=ur.user_id and m.organisation_id=v_org
       and m.membership_status='ACTIVE' and m.revoked_at is null
       and m.effective_from<=now() and (m.effective_to is null or m.effective_to>now())
    )))
 ) then raise exception 'User does not hold the correctly scoped active role authorised for this approval step' using errcode='42501'; end if;

 insert into governance.approval_events(approval_request_id,step_number,decision,reason,actor_user_id)
 values(p_approval_request_id,v_request.current_step,case p_decision when 'APPROVE' then 'APPROVED' else 'REJECTED' end,btrim(p_reason),auth.uid());

 if p_decision='REJECT' then
  update governance.approval_requests set request_status='REJECTED',updated_at=now() where approval_request_id=p_approval_request_id;
  update procurement.supplier_bills set bill_status='VOID',voided_at=now(),voided_by=auth.uid(),void_reason='Rejected under Procurement DoA: '||btrim(p_reason),updated_at=now() where supplier_bill_id=v_request.transaction_id;
  insert into procurement.supplier_bill_events(supplier_bill_id,event_type,event_data,actor_id)
  values(v_request.transaction_id,'DOA_APPROVAL_REJECTED',jsonb_build_object('reason',btrim(p_reason),'approval_request_id',p_approval_request_id,'bill_voided',true),auth.uid());
  return;
 end if;

 select count(*) into v_approvals from governance.approval_events e
 where e.approval_request_id=p_approval_request_id and e.step_number=v_request.current_step and e.decision='APPROVED';
 if v_approvals<v_threshold.required_approvals then return; end if;

 select min(t.step_number) into v_next_step from governance.doa_approval_thresholds t
 where t.policy_version_id=v_request.policy_version_id and t.transaction_type='SUPPLIER_BILL'
  and t.currency_code=v_request.currency_code and t.is_active and t.step_number>v_request.current_step
  and v_request.amount>=t.minimum_amount and (t.maximum_amount is null or v_request.amount<=t.maximum_amount);
 if v_next_step is not null then
  update governance.approval_requests set current_step=v_next_step,updated_at=now() where approval_request_id=p_approval_request_id;
  return;
 end if;

 update governance.approval_requests set request_status='APPROVED',updated_at=now() where approval_request_id=p_approval_request_id;
 perform procurement.approve_supplier_bill(v_request.transaction_id,auth.uid());
 insert into procurement.supplier_bill_events(supplier_bill_id,event_type,event_data,actor_id)
 values(v_request.transaction_id,'DOA_APPROVED',jsonb_build_object('approval_request_id',p_approval_request_id,'policy_version_id',v_request.policy_version_id),auth.uid());
end;$f$;

-- Keep the legacy one-step public endpoint from bypassing the configured DoA chain.
create or replace function public.approve_supplier_bill(p_supplier_bill_id uuid)
returns void language plpgsql security definer set search_path=''
as $f$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('procurement.supplier_bills.approve',null) then raise exception 'Supplier bill approval permission required' using errcode='42501'; end if;
 if not exists(select 1 from governance.approval_requests ar where ar.transaction_type='SUPPLIER_BILL'
   and ar.transaction_id=p_supplier_bill_id and ar.request_status='APPROVED') then
  raise exception 'Supplier bill must complete its active DoA approval chain before it can be approved';
 end if;
 raise exception 'Supplier bill approval is completed by the final DoA approval step';
end;$f$;

revoke all on function public.submit_supplier_bill_for_approval(uuid) from public,anon;
revoke all on function public.decide_supplier_bill_approval(uuid,text,text) from public,anon;
revoke all on function public.approve_supplier_bill(uuid) from public,anon;
grant execute on function public.submit_supplier_bill_for_approval(uuid) to authenticated;
grant execute on function public.decide_supplier_bill_approval(uuid,text,text) to authenticated;
grant execute on function public.approve_supplier_bill(uuid) to authenticated;
commit;
