begin;

create or replace function public.list_goods_receipt_candidates()
returns jsonb
language plpgsql
stable
security definer
set search_path=''
as $function$
declare
  v_data jsonb;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  if not public.has_permission('procurement.receipts.record', null) then
    raise exception 'Goods receipt record permission required' using errcode='42501';
  end if;

  v_data := public.list_receiving_workspace();
  if v_data is null then
    raise exception 'Receiving workspace is not available';
  end if;

  return jsonb_build_object(
    'orders', v_data->'purchase_orders',
    'lines', v_data->'purchase_order_lines',
    'warehouses', v_data->'warehouses',
    'locations', v_data->'storage_locations'
  );
end;
$function$;

revoke all on function public.list_goods_receipt_candidates() from public, anon;
grant execute on function public.list_goods_receipt_candidates() to authenticated;

commit;
