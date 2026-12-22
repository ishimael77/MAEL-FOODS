-- Require documented Tanzanian tax basis and legal approval before quotation use.
DO $patch$
DECLARE d text;
BEGIN
 SELECT pg_get_functiondef('public.create_customer_quotation_draft(uuid,uuid,text,date,text,text,jsonb,jsonb,jsonb)'::regprocedure) INTO d;
 d:=replace(d,'SELECT tc.calculation_method INTO v_method FROM core.tax_codes tc WHERE tc.tax_code_id=v_tax_code AND tc.is_active;',
 'SELECT tc.calculation_method INTO v_method FROM core.tax_codes tc WHERE tc.tax_code_id=v_tax_code AND tc.is_active AND tc.country_id=(SELECT c.country_id FROM core.countries c WHERE c.country_code_alpha2=''TZ'' AND c.is_active);');
 d:=replace(d,'IF v_method=''NONE'' THEN v_tax_rate:=NULL;v_rate:=0;v_basis:=''DECIMAL'';',
 'IF v_method=''NONE'' THEN
   IF NOT EXISTS(SELECT 1 FROM core.tax_codes tc WHERE tc.tax_code_id=v_tax_code AND nullif(btrim(tc.description),'''') IS NOT NULL) THEN RAISE EXCEPTION ''Tax exemption code requires a documented legal description''; END IF;
   v_tax_rate:=NULL;v_rate:=0;v_basis:=''DECIMAL'';');
 d:=replace(d,'AND (tr.effective_to IS NULL OR tr.effective_to>=CURRENT_DATE)
   ORDER BY tr.effective_from DESC LIMIT 1;',
 'AND (tr.effective_to IS NULL OR tr.effective_to>=CURRENT_DATE)
    AND nullif(btrim(tr.legal_reference),'''') IS NOT NULL AND nullif(btrim(tr.approval_reference),'''') IS NOT NULL
   ORDER BY tr.effective_from DESC LIMIT 1;');
 EXECUTE d;
 SELECT pg_get_functiondef('public.list_active_customer_tax_codes()'::regprocedure) INTO d;
 d:=replace(d,'WHERE r.tax_code_id=tc.tax_code_id AND r.is_active AND r.effective_from<=CURRENT_DATE
   AND (r.effective_to IS NULL OR r.effective_to>=CURRENT_DATE)',
 'WHERE r.tax_code_id=tc.tax_code_id AND r.is_active AND r.effective_from<=CURRENT_DATE
   AND (r.effective_to IS NULL OR r.effective_to>=CURRENT_DATE)
   AND nullif(btrim(r.legal_reference),'''') IS NOT NULL AND nullif(btrim(r.approval_reference),'''') IS NOT NULL');
 d:=replace(d,'WHERE tc.is_active AND (tc.calculation_method=''NONE'' OR tr.tax_rate_id IS NOT NULL);',
 'WHERE tc.is_active AND tc.country_id=(SELECT c.country_id FROM core.countries c WHERE c.country_code_alpha2=''TZ'' AND c.is_active)
  AND ((tc.calculation_method=''NONE'' AND nullif(btrim(tc.description),'''') IS NOT NULL) OR tr.tax_rate_id IS NOT NULL);');
 EXECUTE d;
END
$patch$;