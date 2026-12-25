-- Finance read workspace: trial balance, AR, AP, ageing, journals and bank reconciliation.
BEGIN;
INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id FROM identity.roles r CROSS JOIN identity.permissions p
WHERE r.role_code IN ('PLATFORM_ADMIN','MANAGING_DIRECTOR','FINANCE_MANAGER','FINANCE_OFFICER')
AND p.permission_code IN ('finance.reports.read','finance.journals.read','finance.reconciliation.read')
ON CONFLICT DO NOTHING;
CREATE OR REPLACE FUNCTION public.list_finance_workspace()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_result jsonb;v_report_read boolean;v_journal_read boolean;v_recon_read boolean;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 v_report_read:=EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='finance.reports.read');
 v_journal_read:=EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='finance.journals.read');
 v_recon_read:=EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='finance.reconciliation.read');
 IF NOT (v_report_read OR v_journal_read OR v_recon_read) THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 SELECT jsonb_build_object(
 'trial_balance',CASE WHEN v_report_read THEN COALESCE((SELECT jsonb_agg(jsonb_build_object('ledger_book_id',t.ledger_book_id,'account_id',t.account_id,'account_code',t.account_code,'account_name',t.account_name,'account_type',t.account_type,'normal_balance',t.normal_balance,'total_debits',t.total_debits,'total_credits',t.total_credits,'net_debit_balance',t.net_debit_balance,'net_credit_balance',t.net_credit_balance) ORDER BY t.account_code) FROM finance.trial_balance t),'[]'::jsonb) ELSE '[]'::jsonb END,
 'receivables',CASE WHEN v_report_read THEN COALESCE((SELECT jsonb_agg(jsonb_build_object('customer_invoice_id',b.customer_invoice_id,'invoice_number',b.invoice_number,'customer_name',COALESCE(o.trading_name,o.legal_name),'currency_code',b.currency_code,'invoice_date',b.invoice_date,'due_date',b.due_date,'invoice_total',b.invoice_total,'amount_paid',b.amount_paid,'outstanding_amount',b.outstanding_amount,'settlement_status',b.settlement_status) ORDER BY b.invoice_date DESC) FROM sales.customer_invoice_balances b JOIN org.organisations o ON o.organisation_id=b.organisation_id),'[]'::jsonb) ELSE '[]'::jsonb END,
 'payables',CASE WHEN v_report_read THEN COALESCE((SELECT jsonb_agg(jsonb_build_object('supplier_bill_id',b.supplier_bill_id,'supplier_bill_number',b.supplier_bill_number,'supplier_name',COALESCE(o.trading_name,o.legal_name),'currency_code',b.currency_code,'invoice_date',b.invoice_date,'due_date',b.due_date,'bill_status',b.bill_status,'bill_total',b.bill_total,'paid_amount',b.paid_amount,'held_amount',b.held_amount,'undisputed_outstanding',b.undisputed_outstanding,'total_outstanding',b.total_outstanding) ORDER BY b.invoice_date DESC) FROM finance.supplier_bill_balances b JOIN org.organisations o ON o.organisation_id=b.supplier_organisation_id),'[]'::jsonb) ELSE '[]'::jsonb END,
 'ap_ageing',CASE WHEN v_report_read THEN COALESCE((SELECT jsonb_agg(jsonb_build_object('supplier_organisation_id',a.supplier_organisation_id,'supplier_name',COALESCE(o.trading_name,o.legal_name),'currency_code',a.currency_code,'total_outstanding',a.total_outstanding,'current_not_overdue',a.current_not_overdue,'overdue_1_30_days',a.overdue_1_30_days,'overdue_31_60_days',a.overdue_31_60_days,'overdue_61_90_days',a.overdue_61_90_days,'overdue_over_90_days',a.overdue_over_90_days) ORDER BY a.total_outstanding DESC) FROM finance.supplier_ap_ageing a JOIN org.organisations o ON o.organisation_id=a.supplier_organisation_id),'[]'::jsonb) ELSE '[]'::jsonb END,
 'journals',CASE WHEN v_journal_read THEN COALESCE((SELECT jsonb_agg(jsonb_build_object('journal_id',j.journal_id,'journal_number',j.journal_number,'journal_date',j.journal_date,'journal_description',j.journal_description,'journal_source',j.journal_source,'journal_status',j.journal_status,'external_reference',j.external_reference) ORDER BY j.journal_date DESC,j.created_at DESC) FROM finance.journal_entries j),'[]'::jsonb) ELSE '[]'::jsonb END,
 'bank_accounts',CASE WHEN v_recon_read THEN COALESCE((SELECT jsonb_agg(jsonb_build_object('bank_account_id',a.bank_account_id,'account_code',a.account_code,'account_name',a.account_name,'account_kind',a.account_kind,'currency_code',a.currency_code,'institution_name',a.institution_name,'account_reference_masked',a.account_reference_masked,'is_active',a.is_active) ORDER BY a.account_name) FROM finance.bank_accounts a),'[]'::jsonb) ELSE '[]'::jsonb END,
 'reconciliations',CASE WHEN v_recon_read THEN COALESCE((SELECT jsonb_agg(jsonb_build_object('reconciliation_id',r.reconciliation_id,'bank_account_id',r.bank_account_id,'account_name',a.account_name,'period_start',r.period_start,'period_end',r.period_end,'opening_balance',r.opening_balance,'closing_balance',r.closing_balance,'reconciliation_status',r.reconciliation_status,'prepared_at',r.prepared_at,'submitted_at',r.submitted_at,'approved_at',r.approved_at) ORDER BY r.period_end DESC) FROM finance.bank_reconciliations r JOIN finance.bank_accounts a ON a.bank_account_id=r.bank_account_id),'[]'::jsonb) ELSE '[]'::jsonb END
 ) INTO v_result;
 RETURN v_result;
END;
$function$;
REVOKE ALL ON FUNCTION public.list_finance_workspace() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.list_finance_workspace() TO authenticated;
COMMIT;