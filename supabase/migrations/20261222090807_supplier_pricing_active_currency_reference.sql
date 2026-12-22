CREATE OR REPLACE FUNCTION public.list_active_currencies()
RETURNS TABLE(currency_code varchar, currency_name varchar, minor_unit_digits smallint)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.current_user_permissions(NULL::uuid) p
    WHERE p.permission_code IN ('catalog.supplier_prices.read','catalog.supplier_prices.submit')
  ) THEN
    RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501';
  END IF;
  RETURN QUERY
  SELECT c.currency_code, c.currency_name, c.minor_unit_digits
  FROM core.currencies c
  WHERE c.is_active
  ORDER BY c.currency_code;
END;
$function$;
REVOKE ALL ON FUNCTION public.list_active_currencies() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_active_currencies() TO authenticated;
