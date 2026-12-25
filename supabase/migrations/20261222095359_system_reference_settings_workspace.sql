-- Read-only, permission-scoped system reference settings workspace.
BEGIN;
INSERT INTO identity.permissions(permission_code,permission_name,domain_code,resource_code,action_code,permission_description,is_sensitive)
VALUES ('system.settings.read','View system reference settings','SYSTEM','SETTINGS','READ','View reference currencies, units, geographic references and tax configuration.',true)
ON CONFLICT(permission_code) DO UPDATE SET permission_name=EXCLUDED.permission_name,permission_description=EXCLUDED.permission_description,is_active=true;
INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id FROM identity.roles r CROSS JOIN identity.permissions p
WHERE r.role_code IN ('PLATFORM_ADMIN','INTERNAL_AUDITOR') AND p.permission_code='system.settings.read'
ON CONFLICT DO NOTHING;
CREATE OR REPLACE FUNCTION public.list_system_settings()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_result jsonb;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='system.settings.read') THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 SELECT jsonb_build_object(
 'currencies',COALESCE((SELECT jsonb_agg(jsonb_build_object('currency_code',c.currency_code,'currency_name',c.currency_name,'minor_unit_digits',c.minor_unit_digits,'is_active',c.is_active) ORDER BY c.currency_code) FROM core.currencies c),'[]'::jsonb),
 'measurement_units',COALESCE((SELECT jsonb_agg(jsonb_build_object('unit_id',u.unit_id,'unit_code',u.unit_code,'unit_name',u.unit_name,'unit_symbol',u.unit_symbol,'dimension_code',u.dimension_code,'decimal_precision',u.decimal_precision,'is_active',u.is_active) ORDER BY u.dimension_code,u.unit_name) FROM core.measurement_units u),'[]'::jsonb),
 'countries',COALESCE((SELECT jsonb_agg(jsonb_build_object('country_id',c.country_id,'country_code_alpha2',c.country_code_alpha2,'country_code_alpha3',c.country_code_alpha3,'country_name',c.country_name,'is_active',c.is_active) ORDER BY c.country_name) FROM core.countries c),'[]'::jsonb),
 'regions',COALESCE((SELECT jsonb_agg(jsonb_build_object('region_id',r.region_id,'region_code',r.region_code,'region_name',r.region_name,'country_name',c.country_name,'is_active',r.is_active) ORDER BY c.country_name,r.region_name) FROM core.regions r JOIN core.countries c ON c.country_id=r.country_id),'[]'::jsonb),
 'districts',COALESCE((SELECT jsonb_agg(jsonb_build_object('district_id',d.district_id,'district_code',d.district_code,'district_name',d.district_name,'region_name',r.region_name,'is_active',d.is_active) ORDER BY r.region_name,d.district_name) FROM core.districts d JOIN core.regions r ON r.region_id=d.region_id),'[]'::jsonb),
 'tax_codes',COALESCE((SELECT jsonb_agg(jsonb_build_object('tax_code_id',tc.tax_code_id,'tax_code',tc.tax_code,'tax_name',tc.tax_name,'country_name',c.country_name,'tax_category',tc.tax_category,'calculation_method',tc.calculation_method,'description',tc.description,'is_active',tc.is_active) ORDER BY c.country_name,tc.tax_code) FROM core.tax_codes tc JOIN core.countries c ON c.country_id=tc.country_id),'[]'::jsonb),
 'tax_rates',COALESCE((SELECT jsonb_agg(jsonb_build_object('tax_rate_id',tr.tax_rate_id,'tax_code',tc.tax_code,'rate_value',tr.rate_value,'rate_basis',tr.rate_basis,'effective_from',tr.effective_from,'effective_to',tr.effective_to,'legal_reference',tr.legal_reference,'approval_reference',tr.approval_reference,'is_active',tr.is_active) ORDER BY tc.tax_code,tr.effective_from DESC) FROM core.tax_rates tr JOIN core.tax_codes tc ON tc.tax_code_id=tr.tax_code_id),'[]'::jsonb)
 ) INTO v_result;
 RETURN v_result;
END;
$function$;
REVOKE ALL ON FUNCTION public.list_system_settings() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.list_system_settings() TO authenticated;
COMMIT;