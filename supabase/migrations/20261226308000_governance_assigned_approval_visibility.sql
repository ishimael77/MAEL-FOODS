begin;

-- Decision-capable users can open the Governance workspace, but only see
-- pending requests assigned to their current active role unless they also
-- hold the broader governance.approvals.read permission.
create or replace function public.list_governance_workspace()
returns jsonb
language plpgsql stable security definer set search_path=''
as $function$
declare
 v_result jsonb;
 v_policy_read boolean;
 v_approval_full_read boolean;
 v_approval_decide boolean;
 v_approval_read boolean;
 v_risk_read boolean;
 v_org uuid;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;

 v_policy_read:=exists(select 1 from public.current_user_permissions(null::uuid) p
  where p.permission_code in ('governance.policies.read','governance.policies.manage','governance.policies.approve'));
 v_approval_full_read:=exists(select 1 from public.current_user_permissions(null::uuid) p
  where p.permission_code='governance.approvals.read');
 v_approval_decide:=exists(select 1 from public.current_user_permissions(null::uuid) p
  where p.permission_code='governance.approvals.decide');
 v_approval_read:=v_approval_full_read or v_approval_decide;
 v_risk_read:=exists(select 1 from public.current_user_permissions(null::uuid) p
  where p.permission_code in ('governance.risks.read','governance.risks.manage'));
 if not(v_policy_read or v_approval_read or v_risk_read) then
  raise exception 'Permission denied' using errcode='42501';
 end if;
 select organisation_id into v_org from org.organisations where organisation_code='MAEL-HQ' limit 1;

 select jsonb_build_object(
  'policies',case when v_policy_read then coalesce((
   select jsonb_agg(jsonb_build_object(
    'policy_version_id',p.policy_version_id,'policy_code',p.policy_code,'policy_title',p.policy_title,
    'version_number',p.version_number,'policy_status',p.policy_status,'effective_from',p.effective_from,
    'effective_to',p.effective_to,'proposed_by',p.proposed_by,'submitted_by',p.submitted_by,
    'approved_by',p.approved_by,'approved_at',p.approved_at,
    'board_resolution_reference',p.board_resolution_reference,'decision_reason',p.decision_reason,
    'threshold_count',(select count(*) from governance.doa_approval_thresholds t where t.policy_version_id=p.policy_version_id)
   ) order by p.created_at desc) from governance.doa_policy_versions p
  ),'[]'::jsonb) else '[]'::jsonb end,
  'policy_events',case when v_policy_read then coalesce((
   select jsonb_agg(jsonb_build_object(
    'policy_version_id',e.policy_version_id,'event_type',e.event_type,'actor_user_id',e.actor_user_id,
    'reason',e.reason,'event_detail',e.event_detail,'created_at',e.created_at
   ) order by e.created_at desc) from governance.doa_policy_events e
  ),'[]'::jsonb) else '[]'::jsonb end,
  'thresholds',case when v_policy_read then coalesce((
   select jsonb_agg(jsonb_build_object(
    'threshold_id',t.threshold_id,'policy_version_id',t.policy_version_id,
    'transaction_type',t.transaction_type,'currency_code',t.currency_code,
    'minimum_amount',t.minimum_amount,'maximum_amount',t.maximum_amount,
    'step_number',t.step_number,'approver_role',r.role_code,
    'required_approvals',t.required_approvals,'is_active',t.is_active
   ) order by t.transaction_type,t.currency_code,t.step_number)
   from governance.doa_approval_thresholds t join identity.roles r on r.role_id=t.approver_role_id
  ),'[]'::jsonb) else '[]'::jsonb end,
  'approval_requests',case when v_approval_read then coalesce((
   select jsonb_agg(jsonb_build_object(
    'approval_request_id',a.approval_request_id,'transaction_type',a.transaction_type,
    'transaction_id',a.transaction_id,'amount',a.amount,'currency_code',a.currency_code,
    'request_status',a.request_status,'current_step',a.current_step,'created_at',a.created_at
   ) order by a.created_at desc)
   from governance.approval_requests a
   where v_approval_full_read or (
    v_approval_decide and (
     (a.request_status='PENDING' and exists(
      select 1 from governance.doa_approval_thresholds t
      join identity.roles r on r.role_id=t.approver_role_id and r.is_active
      join identity.user_roles ur on ur.role_id=t.approver_role_id and ur.user_id=auth.uid()
      join identity.profiles pr on pr.user_id=ur.user_id and pr.profile_status='ACTIVE'
      where t.policy_version_id=a.policy_version_id and t.transaction_type=a.transaction_type
       and t.currency_code=a.currency_code and t.step_number=a.current_step and t.is_active
       and a.amount>=t.minimum_amount and (t.maximum_amount is null or a.amount<=t.maximum_amount)
       and ur.revoked_at is null and ur.effective_from<=now() and (ur.effective_to is null or ur.effective_to>now())
       and ((r.scope_type='SYSTEM' and ur.organisation_id is null)
        or (r.scope_type='ORGANISATION' and ur.organisation_id=v_org and exists(
         select 1 from org.organisation_memberships m where m.user_id=ur.user_id
          and m.organisation_id=v_org and m.membership_status='ACTIVE' and m.revoked_at is null
          and m.effective_from<=now() and (m.effective_to is null or m.effective_to>now())
        )))
     ))
     or exists(select 1 from governance.approval_events own_event
      where own_event.approval_request_id=a.approval_request_id and own_event.actor_user_id=auth.uid())
    )
   )
  ),'[]'::jsonb) else '[]'::jsonb end,
  'roles',coalesce((
   select jsonb_agg(jsonb_build_object('role_code',r.role_code,'role_name',r.role_name) order by r.role_name)
   from identity.roles r where r.is_active
  ),'[]'::jsonb),
  'approval_events',case when v_approval_read then coalesce((
   select jsonb_agg(jsonb_build_object(
    'approval_event_id',e.approval_event_id,'approval_request_id',e.approval_request_id,
    'step_number',e.step_number,'decision',e.decision,'reason',e.reason,
    'actor_user_id',e.actor_user_id,'created_at',e.created_at
   ) order by e.created_at desc)
   from governance.approval_events e
   where v_approval_full_read or exists(
    select 1 from governance.approval_requests a
    where a.approval_request_id=e.approval_request_id and (
     (a.request_status='PENDING' and exists(
      select 1 from governance.doa_approval_thresholds t
      join identity.roles r on r.role_id=t.approver_role_id and r.is_active
      join identity.user_roles ur on ur.role_id=t.approver_role_id and ur.user_id=auth.uid()
      join identity.profiles pr on pr.user_id=ur.user_id and pr.profile_status='ACTIVE'
      where t.policy_version_id=a.policy_version_id and t.transaction_type=a.transaction_type
       and t.currency_code=a.currency_code and t.step_number=a.current_step and t.is_active
       and a.amount>=t.minimum_amount and (t.maximum_amount is null or a.amount<=t.maximum_amount)
       and ur.revoked_at is null and ur.effective_from<=now() and (ur.effective_to is null or ur.effective_to>now())
       and ((r.scope_type='SYSTEM' and ur.organisation_id is null)
        or (r.scope_type='ORGANISATION' and ur.organisation_id=v_org and exists(
         select 1 from org.organisation_memberships m where m.user_id=ur.user_id
          and m.organisation_id=v_org and m.membership_status='ACTIVE' and m.revoked_at is null
          and m.effective_from<=now() and (m.effective_to is null or m.effective_to>now())
        )))
     )) or exists(select 1 from governance.approval_events own_event
       where own_event.approval_request_id=a.approval_request_id and own_event.actor_user_id=auth.uid())
    )
   )
  ),'[]'::jsonb) else '[]'::jsonb end,
  'risks',case when v_risk_read then coalesce((
   select jsonb_agg(jsonb_build_object(
    'risk_id',r.risk_id,'risk_code',r.risk_code,'risk_title',r.risk_title,
    'risk_description',r.risk_description,'risk_category',r.risk_category,
    'owner_role',ro.role_code,'inherent_likelihood',r.inherent_likelihood,
    'inherent_impact',r.inherent_impact,'inherent_score',r.inherent_score,
    'existing_controls',r.existing_controls,'residual_likelihood',r.residual_likelihood,
    'residual_impact',r.residual_impact,'residual_score',r.residual_score,
    'mitigation_plan',r.mitigation_plan,'risk_status',r.risk_status,'review_due_date',r.review_due_date
   ) order by r.inherent_score desc,r.risk_code)
   from governance.risk_register r left join identity.roles ro on ro.role_id=r.owner_role_id
  ),'[]'::jsonb) else '[]'::jsonb end
 ) into v_result;
 return v_result;
end;
$function$;

revoke all on function public.list_governance_workspace() from public,anon;
grant execute on function public.list_governance_workspace() to authenticated;
commit;
