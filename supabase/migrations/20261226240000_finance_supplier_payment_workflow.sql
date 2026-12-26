begin;
insert into identity.permissions(permission_code,permission_name,domain_code,resource_code,action_code,permission_description,is_sensitive)
values
('finance.supplier_payments.read','View supplier payments','FINANCE','SUPPLIER_PAYMENTS','READ','View supplier payment requests, approval and allocation history.',false),
('finance.supplier_payments.record','Record supplier payment requests','FINANCE','SUPPLIER_PAYMENTS','RECORD','Prepare supplier payment requests for Delegation of Authority approval.',true),
('finance.supplier_payments.submit','Submit supplier payment requests for approval','FINANCE','SUPPLIER_PAYMENTS','SUBMIT','Submit supplier payment requests under the active Finance DoA policy.',true),
('finance.supplier_payments.execute','Execute an approved supplier payment','FINANCE','SUPPLIER_PAYMENTS','EXECUTE','Record execution of an independently approved supplier payment.',true),
('finance.supplier_payments.allocate','Allocate a paid supplier payment to approved bills','FINANCE','SUPPLIER_PAYMENTS','ALLOCATE','Allocate a paid supplier payment to an eligible approved supplier bill.',true)
on conflict(permission_code) do update set permission_name=excluded.permission_name,permission_description=excluded.permission_description,is_active=true,is_sensitive=excluded.is_sensitive;

create or replace function public.list_supplier_payment_reference_data()
returns jsonb language plpgsql stable security definer set search_path=''
as $f$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('finance.supplier_payments.record',null) then raise exception 'Supplier payment record permission required' using errcode='42501'; end if;
 return jsonb_build_object(
  'suppliers',coalesce((select jsonb_agg(jsonb_build_object('organisation_id',o.organisation_id,'organisation_name',coalesce(o.trading_name,o.legal_name)) order by coalesce(o.trading_name,o.legal_name))
   from org.organisations o join org.organisation_roles r on r.organisation_id=o.organisation_id
   where r.role_code='SUPPLIER' and r.role_status='ACTIVE' and o.organisation_status='ACTIVE'),'[]'::jsonb),
  'currencies',coalesce((select jsonb_agg(jsonb_build_object('currency_code',c.currency_code,'currency_name',c.currency_name) order by c.currency_code) from core.currencies c where c.is_active),'[]'::jsonb)
 );
end;$f$;

create or replace function public.list_supplier_payments_workspace()
returns jsonb language plpgsql stable security definer set search_path=''
as $f$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('finance.supplier_payments.read',null) then raise exception 'Supplier payment read permission required' using errcode='42501'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object(
  'supplier_payment_id',p.supplier_payment_id,'payment_number',p.payment_number,
  'supplier_organisation_id',p.supplier_organisation_id,'supplier_name',coalesce(o.trading_name,o.legal_name),
  'currency_code',p.currency_code,'payment_amount',p.payment_amount,'payment_method',p.payment_method,
  'payment_reference',p.payment_reference,'payment_date',p.payment_date,'payment_status',p.payment_status,
  'payment_purpose',p.payment_purpose,'requested_by',p.requested_by,'approved_by',p.approved_by,
  'paid_by',p.paid_by,'notes',p.notes,
  'allocated_amount',coalesce((select sum(a.allocated_amount) from finance.supplier_payment_allocations a where a.supplier_payment_id=p.supplier_payment_id and a.allocation_status='ACTIVE'),0)
 ) order by p.created_at desc) from finance.supplier_payments p
 join org.organisations o on o.organisation_id=p.supplier_organisation_id),'[]'::jsonb);
end;$f$;

create or replace function public.record_supplier_payment(
 p_supplier_organisation_id uuid,p_currency_code varchar,p_payment_amount numeric,
 p_payment_method varchar,p_payment_reference varchar,p_payment_date date,p_notes text
)
returns uuid language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_key uuid:=gen_random_uuid();v_number varchar;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('finance.supplier_payments.record',null) then raise exception 'Supplier payment record permission required' using errcode='42501'; end if;
 if p_payment_amount is null or p_payment_amount<=0 or nullif(btrim(p_payment_method),'') is null or p_payment_date is null then raise exception 'Positive amount, payment method and payment date are required'; end if;
 if not exists(select 1 from org.organisation_roles r join org.organisations o on o.organisation_id=r.organisation_id
  where r.organisation_id=p_supplier_organisation_id and r.role_code='SUPPLIER' and r.role_status='ACTIVE' and o.organisation_status='ACTIVE') then raise exception 'An active supplier organisation is required'; end if;
 if not exists(select 1 from core.currencies where currency_code=p_currency_code and is_active) then raise exception 'Active payment currency required'; end if;
 v_number:='SP-'||to_char(clock_timestamp(),'YYYYMMDD')||'-'||upper(substr(replace(v_key::text,'-',''),1,8));
 return finance.record_supplier_payment(v_number,v_key,p_supplier_organisation_id,p_currency_code,p_payment_amount,btrim(p_payment_method),nullif(btrim(p_payment_reference),''),p_payment_date,'BILL_SETTLEMENT',v_user,nullif(btrim(p_notes),''));
end;$f$;

create or replace function public.submit_supplier_payment_for_approval(p_supplier_payment_id uuid)
returns uuid language plpgsql security definer set search_path=''
as $f$
declare v_p finance.supplier_payments%rowtype;v_policy governance.doa_policy_versions%rowtype;v_request uuid;v_max_step integer;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('finance.supplier_payments.submit',null) then raise exception 'Supplier payment submit permission required' using errcode='42501'; end if;
 select * into v_p from finance.supplier_payments where supplier_payment_id=p_supplier_payment_id for update;
 if not found or v_p.payment_status<>'RECORDED' then raise exception 'Only recorded supplier payments can be submitted'; end if;
 select * into v_policy from governance.doa_policy_versions
 where policy_code='FINANCE_DOA' and policy_status='ACTIVE' and effective_from<=current_date
 and (effective_to is null or effective_to>=current_date) order by version_number desc limit 1;
 if not found then raise exception 'No active Board-approved FINANCE_DOA policy exists; configure and activate Finance DoA first'; end if;
 if not exists(select 1 from governance.doa_approval_thresholds t where t.policy_version_id=v_policy.policy_version_id and t.transaction_type='SUPPLIER_PAYMENT' and t.currency_code=v_p.currency_code and t.is_active and v_p.payment_amount>=t.minimum_amount and (t.maximum_amount is null or v_p.payment_amount<=t.maximum_amount) and t.step_number=1) then raise exception 'No Finance DoA threshold covers this payment amount and currency'; end if;
 select max(step_number) into v_max_step from governance.doa_approval_thresholds t where t.policy_version_id=v_policy.policy_version_id and t.transaction_type='SUPPLIER_PAYMENT' and t.currency_code=v_p.currency_code and t.is_active;
 if exists(select 1 from generate_series(1,v_max_step) s where not exists(select 1 from governance.doa_approval_thresholds t where t.policy_version_id=v_policy.policy_version_id and t.transaction_type='SUPPLIER_PAYMENT' and t.currency_code=v_p.currency_code and t.is_active and t.step_number=s)) then raise exception 'Finance DoA approval steps must be sequential from step 1'; end if;
 insert into governance.approval_requests(transaction_type,transaction_id,amount,currency_code,policy_version_id,requested_by,request_status,current_step)
 values('SUPPLIER_PAYMENT',p_supplier_payment_id,v_p.payment_amount,v_p.currency_code,v_policy.policy_version_id,auth.uid(),'PENDING',1)
 on conflict(transaction_type,transaction_id) do update set amount=excluded.amount,currency_code=excluded.currency_code,policy_version_id=excluded.policy_version_id,requested_by=excluded.requested_by,request_status='PENDING',current_step=1,updated_at=now()
 where governance.approval_requests.request_status in ('REJECTED','CANCELLED')
 returning approval_request_id into v_request;
 if v_request is null then raise exception 'A pending or already-approved approval request exists for this payment'; end if;
 update finance.supplier_payments set payment_status='PENDING_APPROVAL' where supplier_payment_id=p_supplier_payment_id;
 insert into finance.supplier_payment_events(supplier_payment_id,event_type,event_data,actor_id)
 values(p_supplier_payment_id,'SUBMITTED_FOR_APPROVAL',jsonb_build_object('approval_request_id',v_request),auth.uid());
 return v_request;
end;$f$;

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
 if not found or v_p.payment_status<>'PENDING_APPROVAL' or v_p.payment_amount<>v_req.amount or v_p.currency_code<>v_req.currency_code then raise exception 'Supplier payment no longer matches its approval snapshot'; end if;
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

create or replace function public.mark_supplier_payment_paid(p_supplier_payment_id uuid)
returns void language plpgsql security definer set search_path=''
as $f$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('finance.supplier_payments.execute',null) then raise exception 'Supplier payment execute permission required' using errcode='42501'; end if;
 perform finance.mark_supplier_payment_paid(p_supplier_payment_id,auth.uid());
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
  'bill_total',b.bill_total,'paid_amount',coalesce(paid.amount,0),'credit_amount',coalesce(credit.amount,0),'held_amount',coalesce(held.amount,0),
  'outstanding_amount',greatest(b.bill_total-coalesce(paid.amount,0)-coalesce(credit.amount,0)-coalesce(held.amount,0),0)
 ) order by b.due_date nulls last,b.invoice_date)
 from procurement.supplier_bills b
 left join lateral(select sum(a.allocated_amount) amount from finance.supplier_payment_allocations a where a.supplier_bill_id=b.supplier_bill_id and a.allocation_status='ACTIVE') paid on true
 left join lateral(select sum(a.allocated_amount) amount from finance.supplier_credit_note_allocations a where a.supplier_bill_id=b.supplier_bill_id and a.allocation_status='ACTIVE') credit on true
 left join lateral(select sum(h.hold_amount) amount from procurement.supplier_bill_holds h where h.supplier_bill_id=b.supplier_bill_id and h.hold_status='ACTIVE') held on true
 where b.supplier_organisation_id=v_p.supplier_organisation_id and b.currency_code=v_p.currency_code
 and b.bill_status in ('APPROVED','PARTIALLY_PAID','DISPUTED')
 and b.bill_total>coalesce(paid.amount,0)+coalesce(credit.amount,0)+coalesce(held.amount,0)
 ),'[]'::jsonb);
end;$f$;

create or replace function public.allocate_supplier_payment(p_supplier_payment_id uuid,p_supplier_bill_id uuid,p_amount numeric)
returns uuid language plpgsql security definer set search_path=''
as $f$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('finance.supplier_payments.allocate',null) then raise exception 'Supplier payment allocation permission required' using errcode='42501'; end if;
 return finance.allocate_supplier_payment(p_supplier_payment_id,p_supplier_bill_id,p_amount,auth.uid());
end;$f$;

revoke all on function public.list_supplier_payment_reference_data() from public,anon;
revoke all on function public.list_supplier_payments_workspace() from public,anon;
revoke all on function public.record_supplier_payment(uuid,varchar,numeric,varchar,varchar,date,text) from public,anon;
revoke all on function public.submit_supplier_payment_for_approval(uuid) from public,anon;
revoke all on function public.decide_supplier_payment_approval(uuid,text,text) from public,anon;
revoke all on function public.mark_supplier_payment_paid(uuid) from public,anon;
revoke all on function public.list_supplier_payment_allocation_bills(uuid) from public,anon;
revoke all on function public.allocate_supplier_payment(uuid,uuid,numeric) from public,anon;
grant execute on function public.list_supplier_payment_reference_data() to authenticated;
grant execute on function public.list_supplier_payments_workspace() to authenticated;
grant execute on function public.record_supplier_payment(uuid,varchar,numeric,varchar,varchar,date,text) to authenticated;
grant execute on function public.submit_supplier_payment_for_approval(uuid) to authenticated;
grant execute on function public.decide_supplier_payment_approval(uuid,text,text) to authenticated;
grant execute on function public.mark_supplier_payment_paid(uuid) to authenticated;
grant execute on function public.list_supplier_payment_allocation_bills(uuid) to authenticated;
grant execute on function public.allocate_supplier_payment(uuid,uuid,numeric) to authenticated;
commit;