-- MAEL FOODS purchase order supplier-price reference and snapshot workflow.
-- Applied to Supabase as 20261222091712_purchase_order_supplier_price_snapshot.
BEGIN;
ALTER TABLE procurement.purchase_order_lines
 ADD COLUMN IF NOT EXISTS supplier_price_history_id uuid REFERENCES catalog.product_price_history(product_price_history_id) ON DELETE RESTRICT,
 ADD COLUMN IF NOT EXISTS supplier_price_snapshot jsonb NOT NULL DEFAULT '{}'::jsonb;
INSERT INTO identity.permissions(permission_code,permission_name,domain_code,resource_code,action_code,permission_description,is_sensitive)
VALUES
 ('procurement.purchase_orders.read','View purchase orders','PROCUREMENT','PURCHASE_ORDERS','READ','View purchase orders and approved supplier-price references.',false),
 ('procurement.purchase_orders.create','Create purchase order drafts','PROCUREMENT','PURCHASE_ORDERS','CREATE','Create draft purchase orders with supplier-price snapshots.',false)
ON CONFLICT(permission_code) DO UPDATE SET permission_name=EXCLUDED.permission_name,permission_description=EXCLUDED.permission_description,is_active=true;
INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id FROM identity.roles r CROSS JOIN identity.permissions p
WHERE r.role_code IN ('PLATFORM_ADMIN','PROCUREMENT_MANAGER')
AND p.permission_code IN ('procurement.purchase_orders.read','procurement.purchase_orders.create')
ON CONFLICT DO NOTHING;

CREATE OR REPLACE FUNCTION public.list_procurement_workspace()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_result jsonb;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code IN ('procurement.purchase_orders.read','procurement.purchase_orders.create')) THEN
  RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 SELECT jsonb_build_object(
 'suppliers',COALESCE((SELECT jsonb_agg(jsonb_build_object('organisation_id',o.organisation_id,'legal_name',o.legal_name,'trading_name',o.trading_name) ORDER BY COALESCE(o.trading_name,o.legal_name))
  FROM org.organisations o JOIN org.organisation_roles r ON r.organisation_id=o.organisation_id
  WHERE o.organisation_status='ACTIVE' AND r.role_code='SUPPLIER' AND r.role_status='ACTIVE' AND r.effective_from<=CURRENT_DATE AND (r.effective_to IS NULL OR r.effective_to>=CURRENT_DATE)),'[]'::jsonb),
 'products',COALESCE((SELECT jsonb_agg(jsonb_build_object('product_id',p.product_id,'product_code',p.product_code,'product_name',p.product_name,'default_unit_id',p.default_unit_id,'unit_name',u.unit_name) ORDER BY p.product_name)
  FROM catalog.products p JOIN core.measurement_units u ON u.unit_id=p.default_unit_id WHERE p.product_status='ACTIVE'),'[]'::jsonb),
 'units',COALESCE((SELECT jsonb_agg(jsonb_build_object('unit_id',u.unit_id,'unit_name',u.unit_name,'unit_symbol',u.unit_symbol) ORDER BY u.unit_name) FROM core.measurement_units u WHERE u.is_active),'[]'::jsonb),
 'currencies',COALESCE((SELECT jsonb_agg(jsonb_build_object('currency_code',c.currency_code,'currency_name',c.currency_name) ORDER BY c.currency_code) FROM core.currencies c WHERE c.is_active),'[]'::jsonb),
 'supplier_products',COALESCE((SELECT jsonb_agg(jsonb_build_object('supplier_product_id',sp.supplier_product_id,'supplier_organisation_id',sp.supplier_organisation_id,'product_id',sp.product_id,'product_variant_id',sp.product_variant_id,'supplier_product_code',sp.supplier_product_code,'supplier_product_name',sp.supplier_product_name,'minimum_order_quantity',sp.minimum_order_quantity,'minimum_order_unit_id',sp.minimum_order_unit_id,'capability_status',sp.capability_status) ORDER BY sp.created_at DESC)
  FROM catalog.supplier_products sp WHERE sp.capability_status='ACTIVE' AND sp.effective_from<=CURRENT_DATE AND (sp.effective_to IS NULL OR sp.effective_to>=CURRENT_DATE)),'[]'::jsonb),
 'approved_prices',COALESCE((SELECT jsonb_agg(jsonb_build_object('product_price_history_id',h.product_price_history_id,'product_id',h.product_id,'product_variant_id',h.product_variant_id,'supplier_organisation_id',h.supplier_organisation_id,'price_amount',h.price_amount,'currency_code',h.currency_code,'unit_id',h.unit_id,'effective_from',h.effective_from,'effective_to',h.effective_to,'quantity_from',h.quantity_from,'quantity_to',h.quantity_to,'tax_inclusive',h.tax_inclusive,'payment_terms_snapshot',h.payment_terms_snapshot,'delivery_terms_snapshot',h.delivery_terms_snapshot) ORDER BY h.recorded_at DESC)
  FROM catalog.product_price_history h WHERE h.price_type='SUPPLIER_COST' AND h.price_source='SUPPLIER_SUBMISSION' AND h.approval_status='APPROVED' AND h.effective_from<=now() AND (h.effective_to IS NULL OR h.effective_to>=now())),'[]'::jsonb),
 'purchase_orders',COALESCE((SELECT jsonb_agg(jsonb_build_object('purchase_order_id',po.purchase_order_id,'purchase_order_number',po.purchase_order_number,'supplier_organisation_id',po.supplier_organisation_id,'supplier_name',COALESCE(o.trading_name,o.legal_name),'currency_code',po.currency_code,'order_status',po.order_status,'order_date',po.order_date,'expected_delivery_date',po.expected_delivery_date,'grand_total',po.grand_total,'created_by',po.created_by) ORDER BY po.order_date DESC,po.purchase_order_number DESC)
  FROM procurement.purchase_orders po JOIN org.organisations o ON o.organisation_id=po.supplier_organisation_id),'[]'::jsonb)
 ) INTO v_result;
 RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.create_purchase_order_draft(
 p_supplier_organisation_id uuid,p_currency_code text,p_lines jsonb,
 p_payment_terms jsonb DEFAULT '{}'::jsonb,p_delivery_terms jsonb DEFAULT '{}'::jsonb,p_expected_delivery_date date DEFAULT NULL
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE
 v_po_id uuid; v_po_number text; v_line jsonb; v_no integer:=0;
 v_product_id uuid; v_variant_id uuid; v_supplier_product_id uuid; v_price_id uuid; v_unit_id uuid;
 v_qty numeric; v_price numeric; v_discount numeric; v_tax numeric; v_freight numeric; v_total numeric;
 v_subtotal numeric:=0; v_discounts numeric:=0; v_taxes numeric:=0; v_freights numeric:=0;
 v_price_record catalog.product_price_history%ROWTYPE; v_product catalog.products%ROWTYPE; v_snapshot jsonb;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='procurement.purchase_orders.create') THEN
  RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 IF p_lines IS NULL OR jsonb_typeof(p_lines)<>'array' OR jsonb_array_length(p_lines)=0 THEN RAISE EXCEPTION 'At least one purchase order line is required'; END IF;
 IF NOT EXISTS(SELECT 1 FROM core.currencies c WHERE c.currency_code=p_currency_code AND c.is_active) THEN RAISE EXCEPTION 'Currency is not active'; END IF;
 IF NOT EXISTS(SELECT 1 FROM org.organisations o JOIN org.organisation_roles r ON r.organisation_id=o.organisation_id WHERE o.organisation_id=p_supplier_organisation_id AND o.organisation_status='ACTIVE' AND r.role_code='SUPPLIER' AND r.role_status='ACTIVE' AND r.effective_from<=CURRENT_DATE AND (r.effective_to IS NULL OR r.effective_to>=CURRENT_DATE)) THEN
  RAISE EXCEPTION 'Supplier organisation and supplier role must be active'; END IF;
 v_po_id:=gen_random_uuid();
 v_po_number:='PO-'||to_char(CURRENT_DATE,'YYYYMMDD')||'-'||upper(substr(replace(v_po_id::text,'-',''),1,8));
 INSERT INTO procurement.purchase_orders(purchase_order_id,purchase_order_number,supplier_organisation_id,currency_code,order_status,order_date,expected_delivery_date,payment_terms_snapshot,delivery_terms_snapshot,created_by)
 VALUES(v_po_id,v_po_number,p_supplier_organisation_id,p_currency_code,'DRAFT',CURRENT_DATE,p_expected_delivery_date,COALESCE(p_payment_terms,'{}'::jsonb),COALESCE(p_delivery_terms,'{}'::jsonb),auth.uid());
 FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
  v_no:=v_no+1; v_product_id:=nullif(v_line->>'product_id','')::uuid; v_variant_id:=nullif(v_line->>'product_variant_id','')::uuid;
  v_supplier_product_id:=nullif(v_line->>'supplier_product_id','')::uuid; v_price_id:=nullif(v_line->>'supplier_price_history_id','')::uuid;
  v_unit_id:=nullif(v_line->>'unit_id','')::uuid; v_qty:=(v_line->>'quantity')::numeric; v_price:=(v_line->>'unit_price')::numeric;
  v_discount:=COALESCE(nullif(v_line->>'discount_amount','')::numeric,0); v_tax:=COALESCE(nullif(v_line->>'tax_amount','')::numeric,0); v_freight:=COALESCE(nullif(v_line->>'freight_amount','')::numeric,0);
  IF v_product_id IS NULL OR v_unit_id IS NULL OR v_qty IS NULL OR v_qty<=0 OR v_price IS NULL OR v_price<0 THEN RAISE EXCEPTION 'Line % has invalid product, unit, quantity or price',v_no; END IF;
  IF v_discount<0 OR v_tax<0 OR v_freight<0 OR v_discount>(v_qty*v_price) THEN RAISE EXCEPTION 'Line % has invalid discount, tax or freight',v_no; END IF;
  SELECT * INTO v_product FROM catalog.products p WHERE p.product_id=v_product_id AND p.product_status='ACTIVE';
  IF NOT FOUND THEN RAISE EXCEPTION 'Line % product is not active',v_no; END IF;
  IF NOT EXISTS(SELECT 1 FROM core.measurement_units u WHERE u.unit_id=v_unit_id AND u.is_active) THEN RAISE EXCEPTION 'Line % unit is not active',v_no; END IF;
  IF v_variant_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM catalog.product_variants pv WHERE pv.product_variant_id=v_variant_id AND pv.product_id=v_product_id AND pv.variant_status='ACTIVE') THEN RAISE EXCEPTION 'Line % variant is not active for product',v_no; END IF;
  IF v_supplier_product_id IS NULL OR NOT EXISTS(SELECT 1 FROM catalog.supplier_products sp WHERE sp.supplier_product_id=v_supplier_product_id AND sp.supplier_organisation_id=p_supplier_organisation_id AND sp.product_id=v_product_id AND sp.capability_status='ACTIVE' AND sp.effective_from<=CURRENT_DATE AND (sp.effective_to IS NULL OR sp.effective_to>=CURRENT_DATE) AND (sp.product_variant_id IS NULL OR sp.product_variant_id IS NOT DISTINCT FROM v_variant_id)) THEN
   RAISE EXCEPTION 'Line % requires an active approved supplier-product capability',v_no; END IF;
  IF v_price_id IS NOT NULL THEN
   SELECT * INTO v_price_record FROM catalog.product_price_history h WHERE h.product_price_history_id=v_price_id AND h.product_id=v_product_id AND h.supplier_organisation_id=p_supplier_organisation_id AND h.price_type='SUPPLIER_COST' AND h.price_source='SUPPLIER_SUBMISSION' AND h.approval_status='APPROVED' AND h.currency_code=p_currency_code AND h.unit_id=v_unit_id AND (h.product_variant_id IS NULL OR h.product_variant_id IS NOT DISTINCT FROM v_variant_id) AND h.effective_from<=now() AND (h.effective_to IS NULL OR h.effective_to>=now()) AND (h.quantity_from IS NULL OR v_qty>=h.quantity_from) AND (h.quantity_to IS NULL OR v_qty<=h.quantity_to);
   IF NOT FOUND THEN RAISE EXCEPTION 'Line % approved supplier price is not valid for this order',v_no; END IF;
   IF v_price_record.price_amount<>v_price THEN RAISE EXCEPTION 'Line % unit price must equal selected approved supplier price',v_no; END IF;
   v_snapshot:=jsonb_build_object('basis','APPROVED_SUPPLIER_PRICE','price_history_id',v_price_record.product_price_history_id,'price_amount',v_price_record.price_amount,'currency_code',v_price_record.currency_code,'unit_id',v_price_record.unit_id,'effective_from',v_price_record.effective_from,'effective_to',v_price_record.effective_to,'quantity_from',v_price_record.quantity_from,'quantity_to',v_price_record.quantity_to,'tax_inclusive',v_price_record.tax_inclusive,'payment_terms',v_price_record.payment_terms_snapshot,'delivery_terms',v_price_record.delivery_terms_snapshot,'reviewed_at',v_price_record.reviewed_at,'reviewed_by',v_price_record.reviewed_by);
  ELSE
   v_snapshot:=jsonb_build_object('basis','MANUAL_QUOTATION','price_amount',v_price,'currency_code',p_currency_code,'unit_id',v_unit_id,'captured_at',now(),'note','Entered from supplier quotation; not linked to approved supplier price history.');
  END IF;
  v_total:=round(v_qty*v_price-v_discount+v_tax+v_freight,4);
  INSERT INTO procurement.purchase_order_lines(purchase_order_id,line_number,supplier_product_id,product_id,product_variant_id,description_snapshot,ordered_quantity,unit_id,unit_price,discount_amount,tax_amount,freight_amount,line_total,expected_delivery_date,supplier_price_history_id,supplier_price_snapshot)
  VALUES(v_po_id,v_no,v_supplier_product_id,v_product_id,v_variant_id,COALESCE(nullif(v_line->>'description',''),v_product.product_name),v_qty,v_unit_id,v_price,v_discount,v_tax,v_freight,v_total,COALESCE(nullif(v_line->>'expected_delivery_date','')::date,p_expected_delivery_date),v_price_id,v_snapshot);
  v_subtotal:=v_subtotal+v_qty*v_price; v_discounts:=v_discounts+v_discount; v_taxes:=v_taxes+v_tax; v_freights:=v_freights+v_freight;
 END LOOP;
 UPDATE procurement.purchase_orders SET subtotal=round(v_subtotal,4),discount_total=round(v_discounts,4),tax_total=round(v_taxes,4),freight_total=round(v_freights,4),grand_total=round(v_subtotal-v_discounts+v_taxes+v_freights,4) WHERE purchase_order_id=v_po_id;
 RETURN v_po_id;
END;
$function$;
REVOKE ALL ON FUNCTION public.list_procurement_workspace() FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.create_purchase_order_draft(uuid,text,jsonb,jsonb,jsonb,date) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.list_procurement_workspace() TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_purchase_order_draft(uuid,text,jsonb,jsonb,jsonb,date) TO authenticated;
COMMIT;