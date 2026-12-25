-- Reconcile main-branch tax-reference and organisation-verification storage hardening.
-- Additive follow-up: do not rewrite the historical quotation migration.
BEGIN;

CREATE OR REPLACE FUNCTION public.list_active_customer_tax_codes()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_result jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.current_user_permissions(NULL::uuid) p
    WHERE p.permission_code IN ('sales.quotations.create','finance.reports.read')
  ) THEN
    RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501';
  END IF;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'tax_code_id',tc.tax_code_id,
        'tax_code',tc.tax_code,
        'tax_name',tc.tax_name,
        'calculation_method',tc.calculation_method,
        'tax_rate_id',tr.tax_rate_id,
        'rate_value',tr.rate_value,
        'rate_basis',tr.rate_basis
      ) ORDER BY tc.tax_name
    ),
    '[]'::jsonb
  )
  INTO v_result
  FROM core.tax_codes tc
  LEFT JOIN LATERAL (
    SELECT r.tax_rate_id,r.rate_value,r.rate_basis
    FROM core.tax_rates r
    WHERE r.tax_code_id=tc.tax_code_id
      AND r.is_active
      AND r.effective_from<=CURRENT_DATE
      AND (r.effective_to IS NULL OR r.effective_to>=CURRENT_DATE)
      AND nullif(btrim(r.legal_reference),'') IS NOT NULL
      AND nullif(btrim(r.approval_reference),'') IS NOT NULL
    ORDER BY r.effective_from DESC
    LIMIT 1
  ) tr ON true
  WHERE tc.is_active
    AND tc.country_id=(
      SELECT c.country_id
      FROM core.countries c
      WHERE c.country_code_alpha2='TZ' AND c.is_active
    )
    AND (
      (tc.calculation_method='NONE' AND nullif(btrim(tc.description),'') IS NOT NULL)
      OR tr.tax_rate_id IS NOT NULL
    );

  RETURN v_result;
END;
$function$;

REVOKE ALL ON FUNCTION public.list_active_customer_tax_codes() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.list_active_customer_tax_codes() TO authenticated;

DROP POLICY IF EXISTS "Org verification upload" ON storage.objects;
CREATE POLICY "Org verification upload" ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id='organisation-verification-documents'
    AND (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    AND EXISTS (
      SELECT 1 FROM identity.current_user_permissions(NULL::uuid) p
      WHERE p.permission_code='org.verifications.manage'
    )
  );

DROP POLICY IF EXISTS "Org verification read" ON storage.objects;
CREATE POLICY "Org verification read" ON storage.objects
  FOR SELECT TO authenticated
  USING (
    bucket_id='organisation-verification-documents'
    AND (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    AND EXISTS (
      SELECT 1 FROM identity.current_user_permissions(NULL::uuid) p
      WHERE p.permission_code IN ('org.organisations.detail.read','org.verifications.review')
    )
  );

DROP POLICY IF EXISTS "Org verification delete" ON storage.objects;
CREATE POLICY "Org verification delete" ON storage.objects
  FOR DELETE TO authenticated
  USING (
    bucket_id='organisation-verification-documents'
    AND (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    AND EXISTS (
      SELECT 1 FROM identity.current_user_permissions(NULL::uuid) p
      WHERE p.permission_code='org.verifications.review'
    )
  );

COMMIT;
