-- Approved customer-price-backed quotation drafts and maker-checker lifecycle.
BEGIN;
ALTER TABLE sales.quotations ADD COLUMN IF NOT EXISTS sent_at timestamptz,ADD COLUMN IF NOT EXISTS sent_by uuid REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,ADD COLUMN IF NOT EXISTS sent_reference varchar(160);
INSERT INTO identity.permissions(permission_code,permission_name,domain_code,resource_code,action_code,permission_description,is_sensitive)
VALUES ('sales.quotations.send','Record quotation dispatch','SALES','QUOTATIONS','SEND','Record a quotation as sent after authorised external communication.',true)
ON CONFLICT(permission_code) DO UPDATE SET permission_name=EXCLUDED.permission_name,permission_description=EXCLUDED.permission_description,is_active=true;
INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id FROM identity.roles r CROSS JOIN identity.permissions p
WHERE (r.role_code IN ('PLATFORM_ADMIN','SALES_MANAGER') AND p.permission_code IN ('sales.quotations.create','sales.quotations.submit','sales.quotations.approve','sales.quotations.send'))
 OR (r.role_code='SALES_OFFICER' AND p.permission_code IN ('sales.quotations.create','sales.quotations.submit','sales.quotations.send'))
 OR (r.role_code='MANAGING_DIRECTOR' AND p.permission_code='sales.quotations.approve')
ON CONFLICT DO NOTHING;
CREATE OR REPLACE FUNCTION public.list_customer_quote_reference_data(p_customer_organisation_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_result jsonb;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code IN ('sales.quotations.create','sales.pricing.read')) THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM org.organisations o JOIN org.organisation_roles r ON r.organisation_id=o.organisation_id WHERE o.organisation_id=p_customer_organisation_id AND o.organisation_status='ACTIVE' AND r.role_code='CUSTOMER' AND r.role_status='ACTIVE' AND r.effective_from<=CURRENT_DATE AND (r.effective_to IS NULL OR r.effective_to>=CURRENT_DATE)) THEN RAISE EXCEPTION 'Customer organisation and customer role must be active'; END IF;
 SELECT jsonb_build_object(
 'products',COALESCE((SELECT jsonb_agg(jsonb_build_object('product_id',p.product_id,'product_code',p.product_code,'product_name',p.product_name,'default_unit_id',p.default_unit_id,'unit_name',u.unit_name) ORDER BY p.product_name) FROM catalog.products p JOIN core.measurement_units u ON u.unit_id=p.default_unit_id WHERE p.product_status='ACTIVE'),'[]'::jsonb),
 'units',COALESCE((SELECT jsonb_agg(jsonb_build_object('unit_id',u.unit_id,'unit_name',u.unit_name,'unit_symbol',u.unit_symbol) ORDER BY u.unit_name) FROM core.measurement_units u WHERE u.is_active),'[]'::jsonb),
 'currencies',COALESCE((SELECT jsonb_agg(jsonb_build_object('currency_code',c.currency_code,'currency_name',c.currency_name) ORDER BY c.currency_code) FROM core.currencies c WHERE c.is_active),'[]'::jsonb),
 'price_references',COALESCE((SELECT jsonb_agg(x ORDER BY x->>'product_name',x->>'price_source',x->>'price_list_name') FROM (
  SELECT jsonb_build_object('price_source','PRICE_LIST','pricing_reference_id',pli.price_list_item_id,'price_list_name',pl.price_list_name,'customer_organisation_id',pl.customer_organisation_id,'currency_code',pl.currency_code,'product_id',pli.product_id,'product_variant_id',pli.product_variant_id,'product_name',p.product_name,'unit_id',pli.unit_id,'unit_name',u.unit_name,'unit_price',pli.unit_price,'minimum_quantity',pli.minimum_quantity,'maximum_quantity',pli.maximum_quantity,'effective_from',pli.effective_from,'effective_to',pli.effective_to) x
  FROM sales.price_list_items pli JOIN sales.price_lists pl ON pl.price_list_id=pli.price_list_id JOIN catalog.products p ON p.product_id=pli.product_id JOIN core.measurement_units u ON u.unit_id=pli.unit_id
  WHERE pl.price_list_status='ACTIVE' AND pl.effective_from<=now() AND (pl.effective_to IS NULL OR pl.effective_to>now()) AND (pl.customer_organisation_id IS NULL OR pl.customer_organisation_id=p_customer_organisation_id) AND pli.effective_from<=now() AND (pli.effective_to IS NULL OR pli.effective_to>now())
  UNION ALL
  SELECT jsonb_build_object('price_source','CUSTOMER_AGREEMENT','pricing_reference_id',l.agreement_line_id,'price_list_name',a.agreement_code,'customer_organisation_id',a.organisation_id,'currency_code',a.currency_code,'product_id',l.product_id,'product_variant_id',l.product_variant_id,'product_name',p.product_name,'unit_id',l.unit_id,'unit_name',u.unit_name,'unit_price',l.agreed_unit_price,'minimum_quantity',l.minimum_quantity,'maximum_quantity',NULL,'effective_from',l.effective_from,'effective_to',l.effective_to) x
  FROM sales.customer_pricing_agreement_lines l JOIN sales.customer_pricing_agreements a ON a.pricing_agreement_id=l.pricing_agreement_id JOIN catalog.products p ON p.product_id=l.product_id JOIN core.measurement_units u ON u.unit_id=l.unit_id
  WHERE a.organisation_id=p_customer_organisation_id AND a.agreement_status='ACTIVE' AND a.effective_from<=CURRENT_DATE AND (a.effective_to IS NULL OR a.effective_to>=CURRENT_DATE) AND l.effective_from<=CURRENT_DATE AND (l.effective_to IS NULL OR l.effective_to>=CURRENT_DATE)
 ) q),'[]'::jsonb)
 ) INTO v_result;
 RETURN v_result;
END;
$function$;
-- create_customer_quotation_draft is replaced by the tax snapshot migration before release.
CREATE OR REPLACE FUNCTION public.submit_customer_quotation(p_quotation_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='sales.quotations.submit') THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM sales.quotation_lines WHERE quotation_id=p_quotation_id AND version_no=(SELECT current_version_no FROM sales.quotations WHERE quotation_id=p_quotation_id)) THEN RAISE EXCEPTION 'Quotation must contain lines'; END IF;
 UPDATE sales.quotations SET quotation_status='PENDING_APPROVAL' WHERE quotation_id=p_quotation_id AND quotation_status='DRAFT';
 IF NOT FOUND THEN RAISE EXCEPTION 'Only draft quotations can be submitted'; END IF;
END;
$function$;
CREATE OR REPLACE FUNCTION public.approve_customer_quotation(p_quotation_id uuid,p_decision text,p_reason text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='sales.quotations.approve') THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 IF p_decision NOT IN ('APPROVE','REJECT') OR nullif(btrim(p_reason),'') IS NULL THEN RAISE EXCEPTION 'A decision and reason are required'; END IF;
 UPDATE sales.quotations SET quotation_status=CASE p_decision WHEN 'APPROVE' THEN 'APPROVED' ELSE 'REJECTED' END,approved_by=CASE WHEN p_decision='APPROVE' THEN auth.uid() ELSE NULL END,approved_at=CASE WHEN p_decision='APPROVE' THEN now() ELSE NULL END
 WHERE quotation_id=p_quotation_id AND quotation_status='PENDING_APPROVAL' AND created_by<>auth.uid();
 IF NOT FOUND THEN RAISE EXCEPTION 'Only pending quotations created by another user can be approved or rejected'; END IF;
END;
$function$;
CREATE OR REPLACE FUNCTION public.mark_customer_quotation_sent(p_quotation_id uuid,p_sent_reference text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='sales.quotations.send') THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 IF nullif(btrim(p_sent_reference),'') IS NULL THEN RAISE EXCEPTION 'Communication reference is required'; END IF;
 UPDATE sales.quotations SET quotation_status='SENT',sent_at=now(),sent_by=auth.uid(),sent_reference=btrim(p_sent_reference) WHERE quotation_id=p_quotation_id AND quotation_status='APPROVED';
 IF NOT FOUND THEN RAISE EXCEPTION 'Only approved quotations can be marked as sent'; END IF;
END;
$function$;
REVOKE ALL ON FUNCTION public.list_customer_quote_reference_data(uuid) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.submit_customer_quotation(uuid) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.approve_customer_quotation(uuid,text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.mark_customer_quotation_sent(uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.list_customer_quote_reference_data(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.submit_customer_quotation(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.approve_customer_quotation(uuid,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mark_customer_quotation_sent(uuid,text) TO authenticated;
COMMIT;