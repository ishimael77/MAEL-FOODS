begin;
alter table finance.supplier_payment_allocations add column if not exists idempotency_key uuid;
create unique index if not exists supplier_payment_allocations_idempotency_key_uq
 on finance.supplier_payment_allocations(idempotency_key) where idempotency_key is not null;

drop function if exists public.allocate_supplier_payment(uuid,uuid,numeric);
create or replace function public.allocate_supplier_payment(p_idempotency_key uuid,p_supplier_payment_id uuid,p_supplier_bill_id uuid,p_amount numeric)
returns uuid language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_p finance.supplier_payments%rowtype;v_b procurement.supplier_bills%rowtype;
 v_paid numeric;v_credit numeric;v_advance numeric;v_held numeric;v_id uuid;v_old finance.supplier_payment_allocations%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('finance.supplier_payments.allocate',null) then raise exception 'Supplier payment allocation permission required' using errcode='42501'; end if;
 if p_idempotency_key is null or p_amount is null or p_amount<=0 then raise exception 'Idempotency key and positive allocation amount are required'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_idempotency_key::text,0));
 select * into v_old from finance.supplier_payment_allocations where idempotency_key=p_idempotency_key;
 if found then
  if v_old.supplier_payment_id<>p_supplier_payment_id or v_old.supplier_bill_id<>p_supplier_bill_id or v_old.allocated_amount<>p_amount then raise exception 'Allocation idempotency key reused with different data'; end if;
  return v_old.supplier_payment_allocation_id;
 end if;
 select * into v_p from finance.supplier_payments where supplier_payment_id=p_supplier_payment_id for update;
 if not found or v_p.payment_status<>'PAID' or v_p.payment_purpose<>'BILL_SETTLEMENT' then raise exception 'Only paid bill-settlement payments can be allocated'; end if;
 select * into v_b from procurement.supplier_bills where supplier_bill_id=p_supplier_bill_id for update;
 if not found or v_b.bill_status not in ('APPROVED','PARTIALLY_PAID','DISPUTED') or v_b.supplier_organisation_id<>v_p.supplier_organisation_id or v_b.currency_code<>v_p.currency_code then raise exception 'Payment and approved bill must match supplier and currency'; end if;
 select coalesce(sum(a.allocated_amount),0) into v_paid from finance.supplier_payment_allocations a where a.supplier_bill_id=p_supplier_bill_id and a.allocation_status='ACTIVE';
 select coalesce(sum(a.allocated_amount),0) into v_credit from finance.supplier_credit_note_allocations a where a.supplier_bill_id=p_supplier_bill_id and a.allocation_status='ACTIVE';
 select coalesce(sum(a.allocated_amount),0) into v_advance from finance.supplier_advance_allocations a where a.supplier_bill_id=p_supplier_bill_id and a.allocation_status='ACTIVE';
 select coalesce(sum(h.hold_amount),0) into v_held from procurement.supplier_bill_holds h where h.supplier_bill_id=p_supplier_bill_id and h.hold_status='ACTIVE';
 if v_paid+v_credit+v_advance+p_amount>v_b.bill_total-v_held then raise exception 'Allocation exceeds remaining undisputed bill balance after advances, credits and holds'; end if;
 v_id:=finance.allocate_supplier_payment(p_supplier_payment_id,p_supplier_bill_id,p_amount,v_user);
 update finance.supplier_payment_allocations set idempotency_key=p_idempotency_key where supplier_payment_allocation_id=v_id;
 select coalesce(sum(a.allocated_amount),0) into v_paid from finance.supplier_payment_allocations a where a.supplier_bill_id=p_supplier_bill_id and a.allocation_status='ACTIVE';
 update procurement.supplier_bills set bill_status=case when v_held>0 then 'DISPUTED' when v_paid+v_credit+v_advance>=v_b.bill_total then 'PAID' else 'PARTIALLY_PAID' end,updated_at=now()
 where supplier_bill_id=p_supplier_bill_id;
 return v_id;
end;$f$;
revoke all on function public.allocate_supplier_payment(uuid,uuid,uuid,numeric) from public,anon;
grant execute on function public.allocate_supplier_payment(uuid,uuid,uuid,numeric) to authenticated;
comment on function public.allocate_supplier_payment(uuid,uuid,uuid,numeric) is 'Idempotently allocates a paid supplier payment to a matching approved bill, accounting for all payment, advance, credit and hold balances.';
commit;