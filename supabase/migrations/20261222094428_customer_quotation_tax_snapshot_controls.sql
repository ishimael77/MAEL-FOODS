-- Snapshot approved Tanzanian tax treatment and rate basis on each customer quotation line.
BEGIN;
ALTER TABLE core.tax_rates ADD COLUMN IF NOT EXISTS rate_basis varchar(12);
UPDATE core.tax_rates SET rate_basis='PERCENT' WHERE rate_basis IS NULL;
ALTER TABLE core.tax_rates ALTER COLUMN rate_basis SET NOT NULL;
ALTER TABLE core.tax_rates ADD CONSTRAINT tax_rates_rate_basis_ck CHECK(rate_basis IN ('PERCENT','DECIMAL'));
ALTER TABLE sales.quotation_lines
 ADD COLUMN IF NOT EXISTS tax_code_id uuid REFERENCES core.tax_codes(tax_code_id) ON DELETE RESTRICT,
 ADD COLUMN IF NOT EXISTS tax_rate_id uuid REFERENCES core.tax_rates(tax_rate_id) ON DELETE RESTRICT,
 ADD COLUMN IF NOT EXISTS tax_rate_value numeric(12,6),
 ADD COLUMN IF NOT EXISTS tax_rate_basis varchar(12),
 ADD COLUMN IF NOT EXISTS tax_calculation_method varchar(12);
CREATE OR REPLACE FUNCTION public.create_customer_quotation_draft(
 p_customer_organisation_id uuid,p_contact_id uuid,p_currency_code text,p_valid_until date,
 p_customer_reference text,p_notes text,p_payment_terms_snapshot jsonb,p_delivery_address_snapshot jsonb,p_lines jsonb
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE
 v_id uuid:=gen_random_uuid();v_number text;v_line jsonb;v_no integer:=0;
 v_product uuid;v_variant uuid;v_unit uuid;v_qty numeric;v_source text;v_ref uuid;v_price numeric;
 v_tax_code uuid;v_tax_rate uuid;v_rate numeric;v_basis text;v_method text;v_tax numeric;v_net numeric;v_line_total numeric;
 v_subtotal numeric:=0;v_tax_total numeric:=0;v_grand_total numeric:=0;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='sales.quotations.create') THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM org.organisations o JOIN org.organisation_roles r ON r.organisation_id=o.organisation_id WHERE o.organisation_id=p_customer_organisation_id AND o.organisation_status='ACTIVE' AND r.role_code='CUSTOMER' AND r.role_status='ACTIVE' AND r.effective_from<=CURRENT_DATE AND (r.effective_to IS NULL OR r.effective_to>=CURRENT_DATE)) THEN RAISE EXCEPTION 'Customer organisation and customer role must be active'; END IF;
 IF p_contact_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM org.organisation_contacts c WHERE c.organisation_contact_id=p_contact_id AND c.organisation_id=p_customer_organisation_id) THEN RAISE EXCEPTION 'Contact does not belong to customer organisation'; END IF;
 IF NOT EXISTS(SELECT 1 FROM core.currencies c WHERE c.currency_code=p_currency_code AND c.is_active) THEN RAISE EXCEPTION 'Currency is not active'; END IF;
 IF p_valid_until IS NULL OR p_valid_until<CURRENT_DATE THEN RAISE EXCEPTION 'Quotation validity date cannot be in the past'; END IF;
 IF p_lines IS NULL OR jsonb_typeof(p_lines)<>'array' OR jsonb_array_length(p_lines)=0 THEN RAISE EXCEPTION 'At least one quotation line is required'; END IF;
 v_number:='QT-'||to_char(CURRENT_DATE,'YYYYMMDD')||'-'||upper(substr(replace(v_id::text,'-',''),1,8));
 INSERT INTO sales.quotations(quotation_id,quotation_number,organisation_id,contact_id,currency_code,quotation_status,quotation_date,valid_until,current_version_no,customer_reference,delivery_address_snapshot,payment_terms_snapshot,notes,created_by)
 VALUES(v_id,v_number,p_customer_organisation_id,p_contact_id,p_currency_code,'DRAFT',CURRENT_DATE,p_valid_until,1,nullif(btrim(p_customer_reference),''),p_delivery_address_snapshot,COALESCE(p_payment_terms_snapshot,'{}'::jsonb),nullif(btrim(p_notes),''),auth.uid());
 FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
  v_no:=v_no+1;v_product:=nullif(v_line->>'product_id','')::uuid;v_variant:=nullif(v_line->>'product_variant_id','')::uuid;
  v_unit:=nullif(v_line->>'unit_id','')::uuid;v_qty:=(v_line->>'quantity')::numeric;v_source:=upper(v_line->>'price_source');v_ref:=nullif(v_line->>'pricing_reference_id','')::uuid;v_tax_code:=nullif(v_line->>'tax_code_id','')::uuid;
  IF v_product IS NULL OR v_unit IS NULL OR v_qty IS NULL OR v_qty<=0 OR v_ref IS NULL OR v_tax_code IS NULL THEN RAISE EXCEPTION 'Quotation line % requires an active product, unit, positive quantity, approved price reference and tax code',v_no; END IF;
  IF NOT EXISTS(SELECT 1 FROM catalog.products p WHERE p.product_id=v_product AND p.product_status='ACTIVE') THEN RAISE EXCEPTION 'Quotation line % product is not active',v_no; END IF;
  IF NOT EXISTS(SELECT 1 FROM core.measurement_units u WHERE u.unit_id=v_unit AND u.is_active) THEN RAISE EXCEPTION 'Quotation line % unit is not active',v_no; END IF;
  IF v_variant IS NOT NULL AND NOT EXISTS(SELECT 1 FROM catalog.product_variants pv WHERE pv.product_variant_id=v_variant AND pv.product_id=v_product AND pv.variant_status='ACTIVE') THEN RAISE EXCEPTION 'Quotation line % variant is not active for product',v_no; END IF;
  IF v_source='PRICE_LIST' THEN
   SELECT pli.unit_price INTO v_price FROM sales.price_list_items pli JOIN sales.price_lists pl ON pl.price_list_id=pli.price_list_id
   WHERE pli.price_list_item_id=v_ref AND pli.product_id=v_product AND (pli.product_variant_id IS NULL OR pli.product_variant_id IS NOT DISTINCT FROM v_variant)
    AND pli.unit_id=v_unit AND p_currency_code=pl.currency_code AND v_qty>=pli.minimum_quantity AND (pli.maximum_quantity IS NULL OR v_qty<=pli.maximum_quantity)
    AND pli.effective_from<=now() AND (pli.effective_to IS NULL OR pli.effective_to>now())
    AND pl.price_list_status='ACTIVE' AND pl.effective_from<=now() AND (pl.effective_to IS NULL OR pl.effective_to>now())
    AND (pl.customer_organisation_id IS NULL OR pl.customer_organisation_id=p_customer_organisation_id);
  ELSIF v_source='CUSTOMER_AGREEMENT' THEN
   SELECT l.agreed_unit_price INTO v_price FROM sales.customer_pricing_agreement_lines l JOIN sales.customer_pricing_agreements a ON a.pricing_agreement_id=l.pricing_agreement_id
   WHERE l.agreement_line_id=v_ref AND l.product_id=v_product AND (l.product_variant_id IS NULL OR l.product_variant_id IS NOT DISTINCT FROM v_variant)
    AND l.unit_id=v_unit AND v_qty>=l.minimum_quantity AND a.organisation_id=p_customer_organisation_id AND a.currency_code=p_currency_code
    AND a.agreement_status='ACTIVE' AND a.effective_from<=CURRENT_DATE AND (a.effective_to IS NULL OR a.effective_to>=CURRENT_DATE)
    AND l.effective_from<=CURRENT_DATE AND (l.effective_to IS NULL OR l.effective_to>=CURRENT_DATE);
  ELSE RAISE EXCEPTION 'Unsupported quotation price source'; END IF;
  IF v_price IS NULL THEN RAISE EXCEPTION 'Quotation line % has no current approved customer price for selected product/quantity/unit/currency',v_no; END IF;
  SELECT tc.calculation_method INTO v_method FROM core.tax_codes tc WHERE tc.tax_code_id=v_tax_code AND tc.is_active;
  IF v_method IS NULL THEN RAISE EXCEPTION 'Quotation line % tax code is not active',v_no; END IF;
  IF v_method='NONE' THEN v_tax_rate:=NULL;v_rate:=0;v_basis:='DECIMAL';
  ELSE
   SELECT tr.tax_rate_id,tr.rate_value,tr.rate_basis INTO v_tax_rate,v_rate,v_basis FROM core.tax_rates tr
   WHERE tr.tax_code_id=v_tax_code AND tr.is_active AND tr.effective_from<=CURRENT_DATE AND (tr.effective_to IS NULL OR tr.effective_to>=CURRENT_DATE)
   ORDER BY tr.effective_from DESC LIMIT 1;
   IF v_tax_rate IS NULL THEN RAISE EXCEPTION 'Quotation line % tax code has no current approved effective rate',v_no; END IF;
   IF v_basis='PERCENT' THEN v_rate:=v_rate/100; END IF;
  END IF;
  v_net:=round(v_qty*v_price,4);
  IF v_method='EXCLUSIVE' THEN v_tax:=round(v_net*v_rate,4);v_line_total:=v_net+v_tax;
  ELSIF v_method='INCLUSIVE' THEN v_tax:=round(v_net*v_rate/(1+v_rate),4);v_line_total:=v_net;
  ELSE v_tax:=0;v_line_total:=v_net; END IF;
  INSERT INTO sales.quotation_lines(quotation_id,version_no,line_no,product_id,product_variant_id,description_snapshot,unit_id,quantity,unit_price,discount_amount,tax_amount,line_total,price_source,pricing_reference_id,tax_code_id,tax_rate_id,tax_rate_value,tax_rate_basis,tax_calculation_method)
  SELECT v_id,1,v_no,p.product_id,v_variant,p.product_name,v_unit,v_qty,v_price,0,v_tax,v_line_total,v_source,v_ref,v_tax_code,v_tax_rate,v_rate,v_basis,v_method FROM catalog.products p WHERE p.product_id=v_product;
  IF v_method='INCLUSIVE' THEN v_subtotal:=v_subtotal+(v_line_total-v_tax); ELSE v_subtotal:=v_subtotal+v_net; END IF;
  v_tax_total:=v_tax_total+v_tax;v_grand_total:=v_grand_total+v_line_total;
 END LOOP;
 INSERT INTO sales.quotation_versions(quotation_id,version_no,currency_code,valid_until,commercial_terms,subtotal,discount_total,tax_total,grand_total,version_reason,created_by)
 VALUES(v_id,1,p_currency_code,p_valid_until,COALESCE(p_payment_terms_snapshot,'{}'::jsonb),round(v_subtotal,4),0,round(v_tax_total,4),round(v_grand_total,4),'Initial quotation draft',auth.uid());
 UPDATE sales.quotations SET subtotal=round(v_subtotal,4),discount_total=0,tax_total=round(v_tax_total,4),grand_total=round(v_grand_total,4) WHERE quotation_id=v_id;
 RETURN v_id;
END;
$function$;
REVOKE ALL ON FUNCTION public.create_customer_quotation_draft(uuid,uuid,text,date,text,text,jsonb,jsonb,jsonb) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.create_customer_quotation_draft(uuid,uuid,text,date,text,text,jsonb,jsonb,jsonb) TO authenticated;
COMMIT;