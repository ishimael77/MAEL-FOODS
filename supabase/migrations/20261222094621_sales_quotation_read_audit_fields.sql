-- Include quotation creator and communication reference in the sales register for maker-checker UI.
DO $patch$
DECLARE d text;
BEGIN
 SELECT pg_get_functiondef('public.list_sales_workspace()'::regprocedure) INTO d;
 d:=replace(d,'''approved_at'',q.approved_at','''approved_at'',q.approved_at,''created_by'',q.created_by,''sent_reference'',q.sent_reference');
 EXECUTE d;
END
$patch$;