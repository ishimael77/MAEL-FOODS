-- Permission-scoped sales, customer, order, invoice and payment read model.
BEGIN;
INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id FROM identity.roles r CROSS JOIN identity.permissions p
WHERE (r.role_code='PLATFORM_ADMIN' AND p.permission_code IN ('sales.orders.read','sales.quotations.read','sales.invoices.read','sales.payments.read','sales.pricing.read'))
 OR (r.role_code='SALES_MANAGER' AND p.permission_code IN ('sales.orders.read','sales.quotations.read','sales.invoices.read','sales.pricing.read'))
 OR (r.role_code='SALES_OFFICER' AND p.permission_code IN ('sales.orders.read','sales.quotations.read','sales.pricing.read'))
 OR (r.role_code='CUSTOMER_SERVICE_OFFICER' AND p.permission_code IN ('sales.orders.read','sales.quotations.read','sales.invoices.read'))
 OR (r.role_code IN ('FINANCE_MANAGER','FINANCE_OFFICER') AND p.permission_code IN ('sales.invoices.read','sales.payments.read'))
ON CONFLICT DO NOTHING;
CREATE OR REPLACE FUNCTION public.list_sales_workspace()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_result jsonb;v_quote_read boolean;v_order_read boolean;v_invoice_read boolean;v_payment_read boolean;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 v_quote_read:=EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='sales.quotations.read');
 v_order_read:=EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='sales.orders.read');
 v_invoice_read:=EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='sales.invoices.read');
 v_payment_read:=EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='sales.payments.read');
 IF NOT (v_quote_read OR v_order_read OR v_invoice_read OR v_payment_read) THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 SELECT jsonb_build_object(
 'customers',CASE WHEN v_quote_read OR v_order_read THEN COALESCE((SELECT jsonb_agg(jsonb_build_object('organisation_id',o.organisation_id,'organisation_code',o.organisation_code,'legal_name',o.legal_name,'trading_name',o.trading_name) ORDER BY COALESCE(o.trading_name,o.legal_name)) FROM org.organisations o JOIN org.organisation_roles r ON r.organisation_id=o.organisation_id WHERE o.organisation_status='ACTIVE' AND r.role_code='CUSTOMER' AND r.role_status='ACTIVE' AND r.effective_from<=CURRENT_DATE AND (r.effective_to IS NULL OR r.effective_to>=CURRENT_DATE)),'[]'::jsonb) ELSE '[]'::jsonb END,
 'quotations',CASE WHEN v_quote_read THEN COALESCE((SELECT jsonb_agg(jsonb_build_object('quotation_id',q.quotation_id,'quotation_number',q.quotation_number,'customer_name',COALESCE(o.trading_name,o.legal_name),'currency_code',q.currency_code,'quotation_status',q.quotation_status,'quotation_date',q.quotation_date,'valid_until',q.valid_until,'current_version_no',q.current_version_no,'grand_total',q.grand_total,'approved_at',q.approved_at) ORDER BY q.quotation_date DESC) FROM sales.quotations q JOIN org.organisations o ON o.organisation_id=q.organisation_id),'[]'::jsonb) ELSE '[]'::jsonb END,
 'orders',CASE WHEN v_order_read THEN COALESCE((SELECT jsonb_agg(jsonb_build_object('sales_order_id',so.sales_order_id,'sales_order_number',so.sales_order_number,'customer_name',COALESCE(o.trading_name,o.legal_name),'currency_code',so.currency_code,'order_status',so.order_status,'order_date',so.order_date,'requested_delivery_date',so.requested_delivery_date,'grand_total',so.grand_total,'credit_status_snapshot',so.credit_status_snapshot) ORDER BY so.order_date DESC) FROM sales.sales_orders so JOIN org.organisations o ON o.organisation_id=so.organisation_id),'[]'::jsonb) ELSE '[]'::jsonb END,
 'invoices',CASE WHEN v_invoice_read THEN COALESCE((SELECT jsonb_agg(jsonb_build_object('customer_invoice_id',b.customer_invoice_id,'invoice_number',b.invoice_number,'customer_name',COALESCE(o.trading_name,o.legal_name),'currency_code',b.currency_code,'invoice_date',b.invoice_date,'due_date',b.due_date,'invoice_total',b.invoice_total,'amount_paid',b.amount_paid,'outstanding_amount',b.outstanding_amount,'settlement_status',b.settlement_status) ORDER BY b.invoice_date DESC) FROM sales.customer_invoice_balances b JOIN org.organisations o ON o.organisation_id=b.organisation_id),'[]'::jsonb) ELSE '[]'::jsonb END,
 'payments',CASE WHEN v_payment_read THEN COALESCE((SELECT jsonb_agg(jsonb_build_object('customer_payment_id',p.customer_payment_id,'receipt_number',p.receipt_number,'customer_name',COALESCE(o.trading_name,o.legal_name),'currency_code',p.currency_code,'payment_amount',p.payment_amount,'payment_method',p.payment_method,'payment_reference',p.payment_reference,'payment_date',p.payment_date,'payment_status',p.payment_status) ORDER BY p.payment_date DESC) FROM sales.customer_payments p JOIN org.organisations o ON o.organisation_id=p.organisation_id),'[]'::jsonb) ELSE '[]'::jsonb END
 ) INTO v_result;
 RETURN v_result;
END;
$function$;
REVOKE ALL ON FUNCTION public.list_sales_workspace() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.list_sales_workspace() TO authenticated;
COMMIT;