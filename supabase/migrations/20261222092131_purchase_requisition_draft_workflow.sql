-- Draft purchase requisition workflow and procurement workspace register.
BEGIN;
INSERT INTO identity.permissions(permission_code,permission_name,domain_code,resource_code,action_code,permission_description,is_sensitive)
VALUES
('procurement.purchase_requisitions.read','View purchase requisitions','PROCUREMENT','PURCHASE_REQUISITIONS','READ','View purchase requisitions and their line details.',false),
('procurement.purchase_requisitions.create','Create purchase requisition drafts','PROCUREMENT','PURCHASE_REQUISITIONS','CREATE','Create draft purchase requisitions for business needs.',false)
ON CONFLICT(permission_code) DO UPDATE SET permission_name=EXCLUDED.permission_name,permission_description=EXCLUDED.permission_description,is_active=true;
INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id FROM identity.roles r CROSS JOIN identity.permissions p
WHERE r.role_code IN ('PLATFORM_ADMIN','PROCUREMENT_MANAGER')
AND p.permission_code IN ('procurement.purchase_requisitions.read','procurement.purchase_requisitions.create')
ON CONFLICT DO NOTHING;

CREATE OR REPLACE FUNCTION public.create_purchase_requisition_draft(
 p_department_code text,p_business_justification text,p_currency_code text,p_required_by_date date,p_lines jsonb
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_id uuid:=gen_random_uuid();v_number text;v_line jsonb;v_no integer:=0;v_product uuid;v_variant uuid;v_unit uuid;v_qty numeric;v_estimate numeric;v_supplier uuid;v_total numeric:=0;v_product_row catalog.products%ROWTYPE;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='procurement.purchase_requisitions.create') THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 IF nullif(btrim(p_department_code),'') IS NULL OR nullif(btrim(p_business_justification),'') IS NULL THEN RAISE EXCEPTION 'Department and business justification are required'; END IF;
 IF NOT EXISTS(SELECT 1 FROM core.currencies c WHERE c.currency_code=p_currency_code AND c.is_active) THEN RAISE EXCEPTION 'Currency is not active'; END IF;
 IF p_required_by_date IS NOT NULL AND p_required_by_date<CURRENT_DATE THEN RAISE EXCEPTION 'Required-by date cannot be in the past'; END IF;
 IF p_lines IS NULL OR jsonb_typeof(p_lines)<>'array' OR jsonb_array_length(p_lines)=0 THEN RAISE EXCEPTION 'At least one requisition line is required'; END IF;
 v_number:='PR-'||to_char(CURRENT_DATE,'YYYYMMDD')||'-'||upper(substr(replace(v_id::text,'-',''),1,8));
 INSERT INTO procurement.purchase_requisitions(requisition_id,requisition_number,requested_by,department_code,requisition_status,required_by_date,business_justification,currency_code,estimated_total)
 VALUES(v_id,v_number,auth.uid(),upper(btrim(p_department_code)),'DRAFT',p_required_by_date,btrim(p_business_justification),p_currency_code,0);
 FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
  v_no:=v_no+1;v_product:=nullif(v_line->>'product_id','')::uuid;v_variant:=nullif(v_line->>'product_variant_id','')::uuid;v_unit:=nullif(v_line->>'unit_id','')::uuid;
  v_qty:=(v_line->>'requested_quantity')::numeric;v_estimate:=nullif(v_line->>'estimated_unit_price','')::numeric;v_supplier:=nullif(v_line->>'preferred_supplier_organisation_id','')::uuid;
  IF v_product IS NULL OR v_unit IS NULL OR v_qty IS NULL OR v_qty<=0 OR (v_estimate IS NOT NULL AND v_estimate<0) THEN RAISE EXCEPTION 'Requisition line % has invalid product, unit, quantity or estimate',v_no; END IF;
  SELECT * INTO v_product_row FROM catalog.products p WHERE p.product_id=v_product AND p.product_status='ACTIVE';
  IF NOT FOUND THEN RAISE EXCEPTION 'Requisition line % product is not active',v_no; END IF;
  IF NOT EXISTS(SELECT 1 FROM core.measurement_units u WHERE u.unit_id=v_unit AND u.is_active) THEN RAISE EXCEPTION 'Requisition line % unit is not active',v_no; END IF;
  IF v_variant IS NOT NULL AND NOT EXISTS(SELECT 1 FROM catalog.product_variants pv WHERE pv.product_variant_id=v_variant AND pv.product_id=v_product AND pv.variant_status='ACTIVE') THEN RAISE EXCEPTION 'Requisition line % variant is not active for product',v_no; END IF;
  IF v_supplier IS NOT NULL AND NOT EXISTS(SELECT 1 FROM org.organisations o JOIN org.organisation_roles r ON r.organisation_id=o.organisation_id WHERE o.organisation_id=v_supplier AND o.organisation_status='ACTIVE' AND r.role_code='SUPPLIER' AND r.role_status='ACTIVE' AND r.effective_from<=CURRENT_DATE AND (r.effective_to IS NULL OR r.effective_to>=CURRENT_DATE)) THEN RAISE EXCEPTION 'Requisition line % preferred supplier is not active',v_no; END IF;
  INSERT INTO procurement.purchase_requisition_lines(requisition_id,line_number,product_id,product_variant_id,requested_quantity,unit_id,estimated_unit_price,preferred_supplier_organisation_id,specification_snapshot)
  VALUES(v_id,v_no,v_product,v_variant,v_qty,v_unit,v_estimate,v_supplier,COALESCE(v_line->'specification_snapshot','{}'::jsonb));
  IF v_estimate IS NOT NULL THEN v_total:=v_total+(v_qty*v_estimate); END IF;
 END LOOP;
 UPDATE procurement.purchase_requisitions SET estimated_total=round(v_total,4) WHERE requisition_id=v_id;
 RETURN v_id;
END;
$function$;
REVOKE ALL ON FUNCTION public.create_purchase_requisition_draft(text,text,text,date,jsonb) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.create_purchase_requisition_draft(text,text,text,date,jsonb) TO authenticated;

CREATE OR REPLACE FUNCTION public.list_procurement_workspace()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_result jsonb;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code IN ('procurement.purchase_orders.read','procurement.purchase_orders.create','procurement.purchase_requisitions.read','procurement.purchase_requisitions.create')) THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 SELECT jsonb_build_object(
 'suppliers',COALESCE((SELECT jsonb_agg(jsonb_build_object('organisation_id',o.organisation_id,'legal_name',o.legal_name,'trading_name',o.trading_name) ORDER BY COALESCE(o.trading_name,o.legal_name)) FROM org.organisations o JOIN org.organisation_roles r ON r.organisation_id=o.organisation_id WHERE o.organisation_status='ACTIVE' AND r.role_code='SUPPLIER' AND r.role_status='ACTIVE' AND r.effective_from<=CURRENT_DATE AND (r.effective_to IS NULL OR r.effective_to>=CURRENT_DATE)),'[]'::jsonb),
 'products',COALESCE((SELECT jsonb_agg(jsonb_build_object('product_id',p.product_id,'product_code',p.product_code,'product_name',p.product_name,'default_unit_id',p.default_unit_id,'unit_name',u.unit_name) ORDER BY p.product_name) FROM catalog.products p JOIN core.measurement_units u ON u.unit_id=p.default_unit_id WHERE p.product_status='ACTIVE'),'[]'::jsonb),
 'units',COALESCE((SELECT jsonb_agg(jsonb_build_object('unit_id',u.unit_id,'unit_name',u.unit_name,'unit_symbol',u.unit_symbol) ORDER BY u.unit_name) FROM core.measurement_units u WHERE u.is_active),'[]'::jsonb),
 'currencies',COALESCE((SELECT jsonb_agg(jsonb_build_object('currency_code',c.currency_code,'currency_name',c.currency_name) ORDER BY c.currency_code) FROM core.currencies c WHERE c.is_active),'[]'::jsonb),
 'supplier_products',COALESCE((SELECT jsonb_agg(jsonb_build_object('supplier_product_id',sp.supplier_product_id,'supplier_organisation_id',sp.supplier_organisation_id,'product_id',sp.product_id,'product_variant_id',sp.product_variant_id,'supplier_product_code',sp.supplier_product_code,'supplier_product_name',sp.supplier_product_name,'minimum_order_quantity',sp.minimum_order_quantity,'minimum_order_unit_id',sp.minimum_order_unit_id,'capability_status',sp.capability_status) ORDER BY sp.created_at DESC) FROM catalog.supplier_products sp WHERE sp.capability_status='ACTIVE' AND sp.effective_from<=CURRENT_DATE AND (sp.effective_to IS NULL OR sp.effective_to>=CURRENT_DATE)),'[]'::jsonb),
 'approved_prices',COALESCE((SELECT jsonb_agg(jsonb_build_object('product_price_history_id',h.product_price_history_id,'product_id',h.product_id,'product_variant_id',h.product_variant_id,'supplier_organisation_id',h.supplier_organisation_id,'price_amount',h.price_amount,'currency_code',h.currency_code,'unit_id',h.unit_id,'effective_from',h.effective_from,'effective_to',h.effective_to,'quantity_from',h.quantity_from,'quantity_to',h.quantity_to,'tax_inclusive',h.tax_inclusive,'payment_terms_snapshot',h.payment_terms_snapshot,'delivery_terms_snapshot',h.delivery_terms_snapshot) ORDER BY h.recorded_at DESC) FROM catalog.product_price_history h WHERE h.price_type='SUPPLIER_COST' AND h.price_source='SUPPLIER_SUBMISSION' AND h.approval_status='APPROVED' AND h.effective_from<=now() AND (h.effective_to IS NULL OR h.effective_to>=now())),'[]'::jsonb),
 'purchase_orders',COALESCE((SELECT jsonb_agg(jsonb_build_object('purchase_order_id',po.purchase_order_id,'purchase_order_number',po.purchase_order_number,'supplier_organisation_id',po.supplier_organisation_id,'supplier_name',COALESCE(o.trading_name,o.legal_name),'currency_code',po.currency_code,'order_status',po.order_status,'order_date',po.order_date,'expected_delivery_date',po.expected_delivery_date,'grand_total',po.grand_total,'created_by',po.created_by) ORDER BY po.order_date DESC,po.purchase_order_number DESC) FROM procurement.purchase_orders po JOIN org.organisations o ON o.organisation_id=po.supplier_organisation_id),'[]'::jsonb),
 'requisitions',COALESCE((SELECT jsonb_agg(jsonb_build_object('requisition_id',pr.requisition_id,'requisition_number',pr.requisition_number,'department_code',pr.department_code,'requisition_status',pr.requisition_status,'required_by_date',pr.required_by_date,'currency_code',pr.currency_code,'estimated_total',pr.estimated_total,'business_justification',pr.business_justification,'created_at',pr.created_at) ORDER BY pr.created_at DESC) FROM procurement.purchase_requisitions pr),'[]'::jsonb)
 ) INTO v_result;
 RETURN v_result;
END;
$function$;
REVOKE ALL ON FUNCTION public.list_procurement_workspace() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.list_procurement_workspace() TO authenticated;
COMMIT;