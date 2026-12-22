-- Permission-scoped dispatch and delivery visibility workspace.
BEGIN;
INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id FROM identity.roles r CROSS JOIN identity.permissions p
WHERE (r.role_code IN ('PLATFORM_ADMIN','OPERATIONS_MANAGER','LOGISTICS_MANAGER','LOGISTICS_OFFICER') AND p.permission_code IN ('logistics.dispatches.read','logistics.deliveries.read'))
 OR (r.role_code IN ('SALES_MANAGER','CUSTOMER_SERVICE_OFFICER') AND p.permission_code='logistics.deliveries.read')
ON CONFLICT DO NOTHING;
CREATE OR REPLACE FUNCTION public.list_logistics_workspace()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_result jsonb;v_dispatch_read boolean;v_delivery_read boolean;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 v_dispatch_read:=EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='logistics.dispatches.read');
 v_delivery_read:=EXISTS(SELECT 1 FROM public.current_user_permissions(NULL::uuid) p WHERE p.permission_code='logistics.deliveries.read');
 IF NOT v_dispatch_read AND NOT v_delivery_read THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
 SELECT jsonb_build_object(
 'warehouses',CASE WHEN v_dispatch_read THEN COALESCE((SELECT jsonb_agg(jsonb_build_object('warehouse_id',w.warehouse_id,'warehouse_code',w.warehouse_code,'warehouse_name',w.warehouse_name,'warehouse_type',w.warehouse_type,'warehouse_status',w.warehouse_status) ORDER BY w.warehouse_name) FROM logistics.warehouses w),'[]'::jsonb) ELSE '[]'::jsonb END,
 'dispatches',CASE WHEN v_dispatch_read THEN COALESCE((SELECT jsonb_agg(jsonb_build_object('dispatch_id',d.dispatch_id,'dispatch_number',d.dispatch_number,'sales_order_number',so.sales_order_number,'customer_name',COALESCE(o.trading_name,o.legal_name),'warehouse_name',w.warehouse_name,'dispatch_status',d.dispatch_status,'carrier_name',d.carrier_name,'driver_name',d.driver_name,'vehicle_registration',d.vehicle_registration,'tracking_reference',d.tracking_reference,'planned_dispatch_at',d.planned_dispatch_at,'dispatched_at',d.dispatched_at,'line_count',(SELECT count(*) FROM logistics.dispatch_lines dl WHERE dl.dispatch_id=d.dispatch_id)) ORDER BY COALESCE(d.planned_dispatch_at,d.created_at) DESC) FROM logistics.dispatches d JOIN sales.sales_orders so ON so.sales_order_id=d.sales_order_id JOIN org.organisations o ON o.organisation_id=so.organisation_id JOIN logistics.warehouses w ON w.warehouse_id=d.warehouse_id),'[]'::jsonb) ELSE '[]'::jsonb END,
 'deliveries',CASE WHEN v_delivery_read THEN COALESCE((SELECT jsonb_agg(jsonb_build_object('delivery_record_id',dr.delivery_record_id,'delivery_number',dr.delivery_number,'dispatch_number',d.dispatch_number,'sales_order_number',so.sales_order_number,'customer_name',COALESCE(o.trading_name,o.legal_name),'delivery_status',dr.delivery_status,'attempted_at',dr.attempted_at,'delivered_at',dr.delivered_at,'received_by_name',dr.received_by_name,'receiver_role',dr.receiver_role,'proof_reference',dr.proof_reference,'accepted_quantity',(SELECT COALESCE(sum(lr.accepted_quantity),0) FROM logistics.delivery_line_results lr WHERE lr.delivery_record_id=dr.delivery_record_id),'rejected_quantity',(SELECT COALESCE(sum(lr.rejected_quantity),0) FROM logistics.delivery_line_results lr WHERE lr.delivery_record_id=dr.delivery_record_id),'disputed_quantity',(SELECT COALESCE(sum(lr.disputed_quantity),0) FROM logistics.delivery_line_results lr WHERE lr.delivery_record_id=dr.delivery_record_id)) ORDER BY dr.created_at DESC) FROM logistics.delivery_records dr JOIN logistics.dispatches d ON d.dispatch_id=dr.dispatch_id JOIN sales.sales_orders so ON so.sales_order_id=d.sales_order_id JOIN org.organisations o ON o.organisation_id=so.organisation_id),'[]'::jsonb) ELSE '[]'::jsonb END
 ) INTO v_result;
 RETURN v_result;
END;
$function$;
REVOKE ALL ON FUNCTION public.list_logistics_workspace() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.list_logistics_workspace() TO authenticated;
COMMIT;