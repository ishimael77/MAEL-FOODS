-- Prevent expired customer quotations from being submitted, approved or marked sent.
DO $patch$
DECLARE d text;
BEGIN
 SELECT pg_get_functiondef('public.submit_customer_quotation(uuid)'::regprocedure) INTO d;
 d:=replace(d,'UPDATE sales.quotations SET quotation_status=''PENDING_APPROVAL'' WHERE quotation_id=p_quotation_id AND quotation_status=''DRAFT'';',
 'UPDATE sales.quotations SET quotation_status=''PENDING_APPROVAL'' WHERE quotation_id=p_quotation_id AND quotation_status=''DRAFT'' AND valid_until>=CURRENT_DATE;');
 d:=replace(d,'IF NOT FOUND THEN RAISE EXCEPTION ''Only draft quotations can be submitted''; END IF;',
 'IF NOT FOUND THEN RAISE EXCEPTION ''Only valid, unexpired draft quotations can be submitted''; END IF;');
 EXECUTE d;
 SELECT pg_get_functiondef('public.approve_customer_quotation(uuid,text,text)'::regprocedure) INTO d;
 d:=replace(d,'WHERE quotation_id=p_quotation_id AND quotation_status=''PENDING_APPROVAL'' AND created_by<>auth.uid();',
 'WHERE quotation_id=p_quotation_id AND quotation_status=''PENDING_APPROVAL'' AND created_by<>auth.uid() AND valid_until>=CURRENT_DATE;');
 d:=replace(d,'Only pending quotations created by another user can be approved or rejected','Only valid, unexpired pending quotations created by another user can be approved or rejected');
 EXECUTE d;
 SELECT pg_get_functiondef('public.mark_customer_quotation_sent(uuid,text)'::regprocedure) INTO d;
 d:=replace(d,'WHERE quotation_id=p_quotation_id AND quotation_status=''APPROVED'';',
 'WHERE quotation_id=p_quotation_id AND quotation_status=''APPROVED'' AND valid_until>=CURRENT_DATE;');
 d:=replace(d,'Only approved quotations can be marked as sent','Only approved, unexpired quotations can be marked as sent');
 EXECUTE d;
END
$patch$;