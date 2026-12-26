begin;
drop function if exists public.record_supplier_payment(uuid,varchar,numeric,varchar,varchar,date,text);
create or replace function public.record_supplier_payment(
 p_idempotency_key uuid,p_supplier_organisation_id uuid,p_currency_code varchar,p_payment_amount numeric,
 p_payment_method varchar,p_payment_reference varchar,p_payment_date date,p_notes text
)
returns uuid language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_number varchar;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('finance.supplier_payments.record',null) then raise exception 'Supplier payment record permission required' using errcode='42501'; end if;
 if p_idempotency_key is null or p_payment_amount is null or p_payment_amount<=0 or nullif(btrim(p_payment_method),'') is null or p_payment_date is null then raise exception 'Idempotency key, positive amount, payment method and payment date are required'; end if;
 if not exists(select 1 from org.organisation_roles r join org.organisations o on o.organisation_id=r.organisation_id
  where r.organisation_id=p_supplier_organisation_id and r.role_code='SUPPLIER' and r.role_status='ACTIVE' and o.organisation_status='ACTIVE') then raise exception 'An active supplier organisation is required'; end if;
 if not exists(select 1 from core.currencies where currency_code=p_currency_code and is_active) then raise exception 'Active payment currency required'; end if;
 v_number:='SP-'||to_char(p_payment_date,'YYYYMMDD')||'-'||upper(substr(replace(p_idempotency_key::text,'-',''),1,8));
 return finance.record_supplier_payment(v_number,p_idempotency_key,p_supplier_organisation_id,p_currency_code,p_payment_amount,btrim(p_payment_method),nullif(btrim(p_payment_reference),''),p_payment_date,'BILL_SETTLEMENT',v_user,nullif(btrim(p_notes),''));
end;$f$;
revoke all on function public.record_supplier_payment(uuid,uuid,varchar,numeric,varchar,varchar,date,text) from public,anon;
grant execute on function public.record_supplier_payment(uuid,uuid,varchar,numeric,varchar,varchar,date,text) to authenticated;
commit;