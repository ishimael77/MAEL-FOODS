begin;
create or replace function public.decide_supplier_payment_approval(p_approval_request_id uuid,p_decision text,p_reason text)
returns void language plpgsql security definer set search_path=''
as $f$
declare v_req governance.approval_requests%rowtype;v_t governance.doa_approval_thresholds%rowtype;v_p finance.supplier_payments%rowtype;v_approvals integer;v_next integer;v_scope text;v_org uuid;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('governance.approvals.decide',null) then raise exception 'Approval decision permission required' using errcode='42501'; end if;
 if p_decision not in ('APPROVE','REJECT') or nullif(btrim(p_reason),'') is null then raise exception 'Decision and reason are required'; end if;
 select * into v_req from governance.approval_requests where approval_request_id=p_approval_request_id for update;
 if not found or v_req.request_status<>'PENDING' or v_req.transaction_type<>'SUPPLIER_PAYMENT' then raise exception 'Pending supplier payment approval not found'; end if;
 if v_req.requested_by=auth.uid() or exists(select 1 from governance.approval_events e where e.approval_request_id=p_approval_request_id and e.actor_user_id=auth.uid()) then raise exception 'Maker-checker: requester or previous step approver cannot decide this step'; end if;
 select * into v_p from finance.supplier_payments where supplier_payment_id=v_req.transaction_id for update;
 if not found or v_p.payment_status<>'PENDING_APPROVAL' or v_p.requested_by<>v_req.requested_by or v_p.payment_amount<>v_req.amount or v_p.currency_code<>v_req.currency_code then raise exception 'Supplier payment no longer matches its approval snapshot'; end if;
 select * into v_t from governance.doa_approval_thresholds t where t.policy_version_id=v_req.policy_version_id and t.transaction_type='SUPPLIER_PAYMENT' and t.currency_code=v_req.currency_code and t.step_number=v_req.current_step and t.is_active and v_req.amount>=t.minimum_amount and (t.maximum_amount is null or v_req.amount<=t.maximum_amount);
 if not found then raise exception 'No active Finance DoA threshold covers this approval step'; end if;
 select organisation_id into v_org from org.organisations where organisation_code='MAEL-HQ' limit 1;
 select r.scope_type into v_scope from identity.roles r where r.role_id=v_t.approver_role_id and r.is_active;
 if v_scope is null then raise exception 'Configured approver role is not active'; end if;
 if not exists(select 1 from identity.role_permissions rp join identity.permissions pm on pm.permission_id=rp.permission_id and pm.is_active where rp.role_id=v_t.approver_role_id and pm.permission_code='governance.approvals.decide') then raise exception 'Configured approver role lacks approval decision permission'; end if;
 if not exists(select 1 from identity.user_roles ur join identity.profiles p on p.user_id=ur.user_id and p.profile_status='ACTIVE'
  where ur.user_id=auth.uid() and ur.role_id=v_t.approver_role_id and ur.revoked_at is null and ur.effective_from<=now() and (ur.effective_to is null or ur.effective_to>now())
  and ((v_scope='SYSTEM' and ur.organisation_id is null) or (v_scope='ORGANISATION' and ur.organisation_id=v_org and exists(select 1 from org.organisation_memberships m where m.user_id=ur.user_id and m.organisation_id=v_org and m.membership_status='ACTIVE')))) then raise exception 'User does not hold the correctly scoped active approver role'; end if;
 insert into governance.approval_events(approval_request_id,step_number,decision,reason,actor_user_id)
 values(p_approval_request_id,v_req.current_step,case when p_decision='APPROVE' then 'APPROVED' else 'REJECTED' end,btrim(p_reason),auth.uid());
 if p_decision='REJECT' then
  update governance.approval_requests set request_status='REJECTED',updated_at=now() where approval_request_id=p_approval_request_id;
  update finance.supplier_payments set payment_status='REJECTED' where supplier_payment_id=v_p.supplier_payment_id;
  insert into finance.supplier_payment_events(supplier_payment_id,event_type,event_data,actor_id) values(v_p.supplier_payment_id,'REJECTED',jsonb_build_object('reason',btrim(p_reason)),auth.uid());
  return;
 end if;
 select count(*) into v_approvals from governance.approval_events e where e.approval_request_id=p_approval_request_id and e.step_number=v_req.current_step and e.decision='APPROVED';
 if v_approvals<v_t.required_approvals then return; end if;
 select min(t.step_number) into v_next from governance.doa_approval_thresholds t where t.policy_version_id=v_req.policy_version_id and t.transaction_type='SUPPLIER_PAYMENT' and t.currency_code=v_req.currency_code and t.is_active and t.step_number>v_req.current_step and v_req.amount>=t.minimum_amount and (t.maximum_amount is null or v_req.amount<=t.maximum_amount);
 if v_next is not null then update governance.approval_requests set current_step=v_next,updated_at=now() where approval_request_id=p_approval_request_id; return; end if;
 update governance.approval_requests set request_status='APPROVED',updated_at=now() where approval_request_id=p_approval_request_id;
 update finance.supplier_payments set payment_status='RECORDED' where supplier_payment_id=v_p.supplier_payment_id;
 perform finance.approve_supplier_payment(v_p.supplier_payment_id,auth.uid());
end;$f$;

create or replace function public.list_supplier_payment_allocation_bills(p_supplier_payment_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $f$
declare v_p finance.supplier_payments%rowtype;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('finance.supplier_payments.allocate',null) then raise exception 'Supplier payment allocation permission required' using errcode='42501'; end if;
 select * into v_p from finance.supplier_payments where supplier_payment_id=p_supplier_payment_id;
 if not found or v_p.payment_status<>'PAID' or v_p.payment_purpose<>'BILL_SETTLEMENT' then raise exception 'Only paid bill-settlement payments can be allocated'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object(
  'supplier_bill_id',b.supplier_bill_id,'supplier_bill_number',b.supplier_bill_number,'supplier_invoice_number',b.supplier_invoice_number,
  'bill_total',b.bill_total,'paid_amount',coalesce(paid.amount,0),'credit_amount',coalesce(credit.amount,0),
  'advance_amount',coalesce(advance.amount,0),'held_amount',coalesce(held.amount,0),
  'outstanding_amount',greatest(b.bill_total-coalesce(paid.amount,0)-coalesce(credit.amount,0)-coalesce(advance.amount,0)-coalesce(held.amount,0),0)
 ) order by b.due_date nulls last,b.invoice_date)
 from procurement.supplier_bills b
 left join lateral(select sum(a.allocated_amount) amount from finance.supplier_payment_allocations a where a.supplier_bill_id=b.supplier_bill_id and a.allocation_status='ACTIVE') paid on true
 left join lateral(select sum(a.allocated_amount) amount from finance.supplier_credit_note_allocations a where a.supplier_bill_id=b.supplier_bill_id and a.allocation_status='ACTIVE') credit on true
 left join lateral(select sum(a.allocated_amount) amount from finance.supplier_advance_allocations a where a.supplier_bill_id=b.supplier_bill_id and a.allocation_status='ACTIVE') advance on true
 left join lateral(select sum(h.hold_amount) amount from procurement.supplier_bill_holds h where h.supplier_bill_id=b.supplier_bill_id and h.hold_status='ACTIVE') held on true
 where b.supplier_organisation_id=v_p.supplier_organisation_id and b.currency_code=v_p.currency_code
 and b.bill_status in ('APPROVED','PARTIALLY_PAID','DISPUTED')
 and b.bill_total>coalesce(paid.amount,0)+coalesce(credit.amount,0)+coalesce(advance.amount,0)+coalesce(held.amount,0)
 ),'[]'::jsonb);
end;$f$;

create or replace function public.allocate_supplier_payment(p_supplier_payment_id uuid,p_supplier_bill_id uuid,p_amount numeric)
returns uuid language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_p finance.supplier_payments%rowtype;v_b procurement.supplier_bills%rowtype;v_paid numeric;v_credit numeric;v_advance numeric;v_held numeric;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('finance.supplier_payments.allocate',null) then raise exception 'Supplier payment allocation permission required' using errcode='42501'; end if;
 if p_amount is null or p_amount<=0 then raise exception 'Allocation amount must be positive'; end if;
 select * into v_p from finance.supplier_payments where supplier_payment_id=p_supplier_payment_id for update;
 if not found or v_p.payment_status<>'PAID' or v_p.payment_purpose<>'BILL_SETTLEMENT' then raise exception 'Only paid bill-settlement payments can be allocated'; end if;
 select * into v_b from procurement.supplier_bills where supplier_bill_id=p_supplier_bill_id for update;
 if not found or v_b.bill_status not in ('APPROVED','PARTIALLY_PAID','DISPUTED') or v_b.supplier_organisation_id<>v_p.supplier_organisation_id or v_b.currency_code<>v_p.currency_code then raise exception 'Payment and approved bill must match supplier and currency'; end if;
 select coalesce(sum(a.allocated_amount),0) into v_paid from finance.supplier_payment_allocations a where a.supplier_bill_id=p_supplier_bill_id and a.allocation_status='ACTIVE';
 select coalesce(sum(a.allocated_amount),0) into v_credit from finance.supplier_credit_note_allocations a where a.supplier_bill_id=p_supplier_bill_id and a.allocation_status='ACTIVE';
 select coalesce(sum(a.allocated_amount),0) into v_advance from finance.supplier_advance_allocations a where a.supplier_bill_id=p_supplier_bill_id and a.allocation_status='ACTIVE';
 select coalesce(sum(h.hold_amount),0) into v_held from procurement.supplier_bill_holds h where h.supplier_bill_id=p_supplier_bill_id and h.hold_status='ACTIVE';
 if v_paid+v_credit+v_advance+p_amount>v_b.bill_total-v_held then raise exception 'Allocation exceeds remaining undisputed bill balance after advances, credits and holds'; end if;
 return finance.allocate_supplier_payment(p_supplier_payment_id,p_supplier_bill_id,p_amount,v_user);
end;$f$;

revoke all on function public.decide_supplier_payment_approval(uuid,text,text) from public,anon;
revoke all on function public.list_supplier_payment_allocation_bills(uuid) from public,anon;
revoke all on function public.allocate_supplier_payment(uuid,uuid,numeric) from public,anon;
grant execute on function public.decide_supplier_payment_approval(uuid,text,text) to authenticated;
grant execute on function public.list_supplier_payment_allocation_bills(uuid) to authenticated;
grant execute on function public.allocate_supplier_payment(uuid,uuid,numeric) to authenticated;
commit;