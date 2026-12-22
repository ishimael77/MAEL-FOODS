-- Submit, approve and issue purchase orders under the active Board-approved DoA.
BEGIN;
ALTER TABLE procurement.purchase_orders ADD COLUMN IF NOT EXISTS issued_by uuid REFERENCES identity.profiles(user_id) ON DELETE RESTRICT, ADD COLUMN IF NOT EXISTS issued_reference varchar(160);
INSERT INTO identity.permissions(permission_code,permission_name,domain_code,resource_code,action_code,permission_description,is_sensitive)
VALUES
('procurement.purchase_orders.submit','Submit purchase orders for approval','PROCUREMENT','PURCHASE_ORDERS','SUBMIT','Submit draft purchase orders through the active Board-approved Delegation of Authority.',true),
('procurement.purchase_orders.issue','Issue approved purchase orders','PROCUREMENT','PURCHASE_ORDERS','ISSUE','Issue Board-authorised purchase orders to suppliers.',true),
('governance.approvals.decide','Decide approval requests','GOVERNANCE','APPROVALS','DECIDE','Approve or reject transactions within the active delegated authority.',true)
ON CONFLICT(permission_code) DO UPDATE SET permission_name=EXCLUDED.permission_name,permission_description=EXCLUDED.permission_description,is_active=true;
INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id FROM identity.roles r CROSS JOIN identity.permissions p
WHERE (r.role_code IN ('PLATFORM_ADMIN','PROCUREMENT_MANAGER') AND p.permission_code IN ('procurement.purchase_orders.submit','procurement.purchase_orders.issue'))
 OR (r.role_code IN ('BOARD_MEMBER','MANAGING_DIRECTOR','FINANCE_MANAGER','OPERATIONS_MANAGER','PROCUREMENT_MANAGER','LOGISTICS_MANAGER','SALES_MANAGER','HR_MANAGER') AND p.permission_code='governance.approvals.decide')
ON CONFLICT DO NOTHING;
CREATE OR REPLACE FUNCTION procurement.guard_purchase_order_header_immutability()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'pg_catalog'
AS $function$
BEGIN
 IF OLD.order_status<>'DRAFT' AND (
  NEW.supplier_organisation_id IS DISTINCT FROM OLD.supplier_organisation_id OR NEW.currency_code IS DISTINCT FROM OLD.currency_code OR
  NEW.order_date IS DISTINCT FROM OLD.order_date OR NEW.expected_delivery_date IS DISTINCT FROM OLD.expected_delivery_date OR
  NEW.payment_terms_snapshot IS DISTINCT FROM OLD.payment_terms_snapshot OR NEW.delivery_terms_snapshot IS DISTINCT FROM OLD.delivery_terms_snapshot OR
  NEW.subtotal IS DISTINCT FROM OLD.subtotal OR NEW.discount_total IS DISTINCT FROM OLD.discount_total OR NEW.tax_total IS DISTINCT FROM OLD.tax_total OR
  NEW.freight_total IS DISTINCT FROM OLD.freight_total OR NEW.grand_total IS DISTINCT FROM OLD.grand_total OR NEW.created_by IS DISTINCT FROM OLD.created_by
 ) THEN RAISE EXCEPTION 'Purchase order commercial terms are locked after submission; use a formally approved amendment'; END IF;
 RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS purchase_order_header_immutability_guard ON procurement.purchase_orders;
CREATE TRIGGER purchase_order_header_immutability_guard BEFORE UPDATE ON procurement.purchase_orders FOR EACH ROW EXECUTE FUNCTION procurement.guard_purchase_order_header_immutability();
CREATE OR REPLACE FUNCTION procurement.guard_purchase_order_line_immutability()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'pg_catalog'
AS $function$
DECLARE v_po_id uuid;v_status text;
BEGIN
 v_po_id:=CASE WHEN TG_OP='DELETE' THEN OLD.purchase_order_id ELSE NEW.purchase_order_id END;
 SELECT order_status INTO v_status FROM procurement.purchase_orders WHERE purchase_order_id=v_po_id;
 IF v_status IS DISTINCT FROM 'DRAFT' THEN RAISE EXCEPTION 'Purchase order lines are locked after submission; use a formally approved amendment'; END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS purchase_order_line_immutability_guard ON procurement.purchase_order_lines;
CREATE TRIGGER purchase_order_line_immutability_guard BEFORE UPDATE OR DELETE ON procurement.purchase_order_lines FOR EACH ROW EXECUTE FUNCTION procurement.guard_purchase_order_line_immutability();
CREATE OR REPLACE FUNCTION public.submit_purchase_order_for_approval(p_purchase_order_id uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_po procurement.purchase_orders%ROWTYPE;v_policy governance.doa_policy_versions%ROWTYPE;v_request uuid;v_max_step integer;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='procurement.purchase_orders.submit') THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO v_po FROM procurement.purchase_orders WHERE purchase_order_id=p_purchase_order_id FOR UPDATE;
 IF NOT FOUND OR v_po.order_status<>'DRAFT' THEN RAISE EXCEPTION 'Only draft purchase orders can be submitted'; END IF;
 IF NOT EXISTS(SELECT 1 FROM procurement.purchase_order_lines WHERE purchase_order_id=p_purchase_order_id) THEN RAISE EXCEPTION 'Purchase order must contain at least one line'; END IF;
 SELECT * INTO v_policy FROM governance.doa_policy_versions WHERE policy_code='PROCUREMENT_DOA' AND policy_status='ACTIVE' AND effective_from<=CURRENT_DATE AND (effective_to IS NULL OR effective_to>=CURRENT_DATE) ORDER BY version_number DESC LIMIT 1;
 IF NOT FOUND THEN RAISE EXCEPTION 'No active Board-approved PROCUREMENT_DOA policy exists; configure and activate the Delegation of Authority first'; END IF;
 IF NOT EXISTS(SELECT 1 FROM governance.doa_approval_thresholds t WHERE t.policy_version_id=v_policy.policy_version_id AND t.transaction_type='PURCHASE_ORDER' AND t.currency_code=v_po.currency_code AND t.is_active AND v_po.grand_total>=t.minimum_amount AND (t.maximum_amount IS NULL OR v_po.grand_total<=t.maximum_amount) AND t.step_number=1) THEN RAISE EXCEPTION 'No approval threshold covers this purchase order amount and currency in the active DoA policy'; END IF;
 SELECT max(step_number) INTO v_max_step FROM governance.doa_approval_thresholds t WHERE t.policy_version_id=v_policy.policy_version_id AND t.transaction_type='PURCHASE_ORDER' AND t.currency_code=v_po.currency_code AND t.is_active;
 IF EXISTS(SELECT 1 FROM generate_series(1,v_max_step) s WHERE NOT EXISTS(SELECT 1 FROM governance.doa_approval_thresholds t WHERE t.policy_version_id=v_policy.policy_version_id AND t.transaction_type='PURCHASE_ORDER' AND t.currency_code=v_po.currency_code AND t.is_active AND t.step_number=s)) THEN RAISE EXCEPTION 'Approval steps must be sequential from step 1'; END IF;
 INSERT INTO governance.approval_requests(transaction_type,transaction_id,amount,currency_code,policy_version_id,requested_by,request_status,current_step)
 VALUES('PURCHASE_ORDER',p_purchase_order_id,v_po.grand_total,v_po.currency_code,v_policy.policy_version_id,auth.uid(),'PENDING',1)
 ON CONFLICT(transaction_type,transaction_id) DO UPDATE SET amount=EXCLUDED.amount,currency_code=EXCLUDED.currency_code,policy_version_id=EXCLUDED.policy_version_id,requested_by=EXCLUDED.requested_by,request_status='PENDING',current_step=1,updated_at=now()
 WHERE governance.approval_requests.request_status IN ('REJECTED','CANCELLED')
 RETURNING approval_request_id INTO v_request;
 IF v_request IS NULL THEN RAISE EXCEPTION 'A pending or already-approved request exists for this purchase order'; END IF;
 UPDATE procurement.purchase_orders SET order_status='PENDING_APPROVAL',submitted_at=now() WHERE purchase_order_id=p_purchase_order_id;
 RETURN v_request;
END;
$function$;
CREATE OR REPLACE FUNCTION public.decide_purchase_order_approval(p_approval_request_id uuid,p_decision text,p_reason text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_request governance.approval_requests%ROWTYPE;v_threshold governance.doa_approval_thresholds%ROWTYPE;v_approvals integer;v_next_step integer;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='governance.approvals.decide') THEN RAISE EXCEPTION 'Approval decision permission required' USING ERRCODE='42501'; END IF;
 IF p_decision NOT IN ('APPROVE','REJECT') OR nullif(btrim(p_reason),'') IS NULL THEN RAISE EXCEPTION 'A decision and reason are required'; END IF;
 SELECT * INTO v_request FROM governance.approval_requests WHERE approval_request_id=p_approval_request_id FOR UPDATE;
 IF NOT FOUND OR v_request.request_status<>'PENDING' THEN RAISE EXCEPTION 'Approval request is not pending'; END IF;
 IF v_request.requested_by=auth.uid() THEN RAISE EXCEPTION 'Maker-checker: requester cannot approve or reject own transaction' USING ERRCODE='42501'; END IF;
 IF EXISTS(SELECT 1 FROM governance.approval_events e WHERE e.approval_request_id=p_approval_request_id AND e.actor_user_id=auth.uid()) THEN RAISE EXCEPTION 'The same user cannot approve multiple steps of one transaction' USING ERRCODE='42501'; END IF;
 SELECT * INTO v_threshold FROM governance.doa_approval_thresholds t WHERE t.policy_version_id=v_request.policy_version_id AND t.transaction_type=v_request.transaction_type AND t.currency_code=v_request.currency_code AND t.step_number=v_request.current_step AND t.is_active;
 IF NOT FOUND THEN RAISE EXCEPTION 'No active approver threshold exists for current step'; END IF;
 IF NOT EXISTS(SELECT 1 FROM identity.user_roles ur WHERE ur.user_id=auth.uid() AND ur.role_id=v_threshold.approver_role_id AND ur.revoked_at IS NULL AND ur.effective_from<=now() AND (ur.effective_to IS NULL OR ur.effective_to>=now())) THEN RAISE EXCEPTION 'User does not hold the role authorised for this approval step' USING ERRCODE='42501'; END IF;
 INSERT INTO governance.approval_events(approval_request_id,step_number,decision,reason,actor_user_id)
 VALUES(p_approval_request_id,v_request.current_step,CASE p_decision WHEN 'APPROVE' THEN 'APPROVED' ELSE 'REJECTED' END,btrim(p_reason),auth.uid());
 IF p_decision='REJECT' THEN
  UPDATE governance.approval_requests SET request_status='REJECTED',updated_at=now() WHERE approval_request_id=p_approval_request_id;
  UPDATE procurement.purchase_orders SET order_status='DRAFT',submitted_at=NULL,approved_by=NULL,approved_at=NULL WHERE purchase_order_id=v_request.transaction_id;
  RETURN;
 END IF;
 SELECT count(*) INTO v_approvals FROM governance.approval_events e WHERE e.approval_request_id=p_approval_request_id AND e.step_number=v_request.current_step AND e.decision='APPROVED';
 IF v_approvals<v_threshold.required_approvals THEN RETURN; END IF;
 SELECT min(step_number) INTO v_next_step FROM governance.doa_approval_thresholds t WHERE t.policy_version_id=v_request.policy_version_id AND t.transaction_type=v_request.transaction_type AND t.currency_code=v_request.currency_code AND t.is_active AND t.step_number>v_request.current_step;
 IF v_next_step IS NOT NULL THEN UPDATE governance.approval_requests SET current_step=v_next_step,updated_at=now() WHERE approval_request_id=p_approval_request_id; RETURN; END IF;
 UPDATE governance.approval_requests SET request_status='APPROVED',updated_at=now() WHERE approval_request_id=p_approval_request_id;
 UPDATE procurement.purchase_orders SET order_status='APPROVED',approved_by=auth.uid(),approved_at=now() WHERE purchase_order_id=v_request.transaction_id;
END;
$function$;
CREATE OR REPLACE FUNCTION public.issue_purchase_order(p_purchase_order_id uuid,p_issued_reference text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='procurement.purchase_orders.issue') THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 UPDATE procurement.purchase_orders SET order_status='ISSUED',issued_at=now(),issued_by=auth.uid(),issued_reference=nullif(btrim(p_issued_reference),'')
 WHERE purchase_order_id=p_purchase_order_id AND order_status='APPROVED' AND approved_by IS NOT NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'Only approved purchase orders can be issued'; END IF;
END;
$function$;
REVOKE ALL ON FUNCTION public.submit_purchase_order_for_approval(uuid) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.decide_purchase_order_approval(uuid,text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.issue_purchase_order(uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.submit_purchase_order_for_approval(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.decide_purchase_order_approval(uuid,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.issue_purchase_order(uuid,text) TO authenticated;
COMMIT;