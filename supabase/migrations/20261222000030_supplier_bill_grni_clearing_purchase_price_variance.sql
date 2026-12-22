-- MAEL FOODS Migration 0030: Supplier Bill GRNI Clearing & Purchase Price Variance
-- Supplier bill approval clears the receipt accrual; it does not recognise inventory a second time.
-- Draft journals only. Tax recoverability is explicitly supplied, never inferred from a statutory rate.
begin;

insert into finance.account_mapping_roles
  (account_role_code,account_role_name,expected_account_type,role_description,is_active)
values
  ('PURCHASE_PRICE_VARIANCE','Purchase Price Variance','EXPENSE',
   'Difference between net supplier-invoiced goods cost and accepted goods receipt accrual. Debit for adverse variance; credit for favourable variance.',true)
on conflict (account_role_code) do update
set account_role_name=excluded.account_role_name,
    expected_account_type=excluded.expected_account_type,
    role_description=excluded.role_description,
    is_active=true;

alter table finance.subledger_journal_build_requests
  drop constraint if exists subledger_build_source_event_check;
alter table finance.subledger_journal_build_requests
  add constraint subledger_build_source_event_check check (
    (source_type='CUSTOMER_INVOICE' and event_code='INVOICE_ISSUED') or
    (source_type='CUSTOMER_PAYMENT' and event_code='PAYMENT_RECEIVED') or
    (source_type='SUPPLIER_BILL' and event_code in ('BILL_APPROVED','BILL_APPROVED_GRNI')) or
    (source_type='SUPPLIER_PAYMENT' and event_code='PAYMENT_PAID') or
    (source_type='INVENTORY_MOVEMENT' and event_code='MOVEMENT_POSTED') or
    (source_type='CUSTOMER_PAYMENT_ALLOCATION' and event_code in ('ALLOCATION_POSTED','ALLOCATION_REVERSED'))
  );

create or replace function finance.build_subledger_journal_draft(
 p_ledger_book_id uuid,p_source_type varchar,p_source_id uuid,p_event_code varchar,
 p_journal_number varchar,p_journal_date date,p_description text,p_currency_code varchar,
 p_exchange_rate numeric,p_lines jsonb,p_idempotency_key uuid,p_actor_id uuid
) returns uuid language plpgsql security definer set search_path=''
as $$
declare
 b finance.ledger_books%rowtype; fp finance.fiscal_periods%rowtype;
 existing finance.subledger_journal_build_requests%rowtype;
 jid uuid; line jsonb; role varchar(48); aid uuid;
 dr numeric(20,4); cr numeric(20,4); total_dr numeric(20,4):=0; total_cr numeric(20,4):=0;
 functional_dr numeric(20,4); functional_cr numeric(20,4); n integer:=0;
 fingerprint text; req_id uuid;
begin
 if p_ledger_book_id is null or p_source_id is null or p_idempotency_key is null or p_actor_id is null
 or p_journal_date is null or p_exchange_rate is null or p_exchange_rate<=0
 or nullif(btrim(p_journal_number),'') is null or nullif(btrim(p_description),'') is null
 or p_lines is null or jsonb_typeof(p_lines)<>'array' or jsonb_array_length(p_lines)<2 then
 raise exception 'Complete journal header, actor, idempotency key and at least two lines are required'; end if;
 if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
 if not (
  (p_source_type='CUSTOMER_INVOICE' and p_event_code='INVOICE_ISSUED') or
  (p_source_type='CUSTOMER_PAYMENT' and p_event_code='PAYMENT_RECEIVED') or
  (p_source_type='SUPPLIER_BILL' and p_event_code in ('BILL_APPROVED','BILL_APPROVED_GRNI')) or
  (p_source_type='SUPPLIER_PAYMENT' and p_event_code='PAYMENT_PAID') or
  (p_source_type='INVENTORY_MOVEMENT' and p_event_code='MOVEMENT_POSTED') or
  (p_source_type='CUSTOMER_PAYMENT_ALLOCATION' and p_event_code in ('ALLOCATION_POSTED','ALLOCATION_REVERSED'))
 ) then raise exception 'Unsupported subledger source/event combination'; end if;
 if not exists(select 1 from core.currencies where currency_code=p_currency_code) then raise exception 'Unknown transaction currency'; end if;
 fingerprint:=md5(concat_ws('|',p_ledger_book_id::text,p_source_type,p_source_id::text,p_event_code,
 p_journal_number,p_journal_date::text,p_description,p_currency_code,p_exchange_rate::text,p_lines::text));
 select * into existing from finance.subledger_journal_build_requests where idempotency_key=p_idempotency_key for update;
 if found then
  if existing.request_fingerprint<>fingerprint then raise exception 'Idempotency key reused with different journal build data'; end if;
  return existing.journal_id;
 end if;
 select * into existing from finance.subledger_journal_build_requests
 where ledger_book_id=p_ledger_book_id and source_type=p_source_type
 and source_id=p_source_id and event_code=p_event_code for update;
 if found then raise exception 'This source event already has a journal build request'; end if;
 select * into b from finance.ledger_books where ledger_book_id=p_ledger_book_id and book_status='ACTIVE' for update;
 if not found then raise exception 'Active ledger book required'; end if;
 if p_currency_code=b.functional_currency_code and p_exchange_rate<>1 then raise exception 'Functional-currency journals must use exchange rate 1'; end if;
 select * into fp from finance.fiscal_periods where ledger_book_id=p_ledger_book_id
 and p_journal_date between start_date and end_date and period_status='OPEN' for update;
 if not found then raise exception 'OPEN fiscal period covering journal date required'; end if;
 for line in select value from jsonb_array_elements(p_lines) loop
  role:=line->>'account_role_code';
  if role is null or nullif(btrim(line->>'description'),'') is null then raise exception 'Each line requires account role and description'; end if;
  if (line?'debit')=(line?'credit') then raise exception 'Each line must contain exactly one debit or credit'; end if;
  dr:=coalesce((line->>'debit')::numeric,0); cr:=coalesce((line->>'credit')::numeric,0);
  if dr<0 or cr<0 or (dr=0 and cr=0) or (dr>0 and cr>0) then raise exception 'Line amount must be positive on exactly one side'; end if;
  aid:=finance.get_mapped_account(p_ledger_book_id,role,p_journal_date);
  functional_dr:=round(dr*p_exchange_rate,4); functional_cr:=round(cr*p_exchange_rate,4);
  total_dr:=total_dr+functional_dr; total_cr:=total_cr+functional_cr; n:=n+1;
 end loop;
 if total_dr=0 or total_dr<>total_cr then raise exception 'Journal unbalanced in functional currency: debit %, credit %',total_dr,total_cr; end if;
 insert into finance.journal_entries(ledger_book_id,fiscal_period_id,journal_number,journal_date,
 journal_description,journal_source,external_reference,journal_status,created_by)
 values(p_ledger_book_id,fp.fiscal_period_id,p_journal_number,p_journal_date,p_description,
 'SYSTEM_ADJUSTMENT',p_source_type||':'||p_source_id::text,'DRAFT',p_actor_id) returning journal_id into jid;
 n:=0;
 for line in select value from jsonb_array_elements(p_lines) loop
  role:=line->>'account_role_code'; dr:=coalesce((line->>'debit')::numeric,0); cr:=coalesce((line->>'credit')::numeric,0);
  aid:=finance.get_mapped_account(p_ledger_book_id,role,p_journal_date); n:=n+1;
  insert into finance.journal_lines(journal_id,ledger_book_id,line_number,account_id,line_description,
  debit_amount,credit_amount,original_currency_code,original_debit_amount,original_credit_amount,exchange_rate)
  values(jid,p_ledger_book_id,n,aid,line->>'description',round(dr*p_exchange_rate,4),
  round(cr*p_exchange_rate,4),p_currency_code,dr,cr,p_exchange_rate);
 end loop;
 insert into finance.subledger_journal_build_requests(idempotency_key,ledger_book_id,source_type,
 source_id,event_code,journal_id,request_fingerprint,requested_by)
 values(p_idempotency_key,p_ledger_book_id,p_source_type,p_source_id,p_event_code,jid,fingerprint,p_actor_id)
 returning build_request_id into req_id;
 insert into finance.subledger_journal_build_events(build_request_id,event_type,event_data,actor_id)
 values(req_id,'DRAFT_BUILT',jsonb_build_object('journal_id',jid,'source_type',p_source_type,
 'source_id',p_source_id,'event_code',p_event_code,'line_count',n,
 'functional_debit',total_dr,'functional_credit',total_cr),p_actor_id);
 return jid;
end $$;

create table finance.supplier_bill_grni_clearing_events (
 event_id uuid primary key default gen_random_uuid(),
 supplier_bill_id uuid not null references procurement.supplier_bills(supplier_bill_id) on delete restrict,
 ledger_book_id uuid not null references finance.ledger_books(ledger_book_id) on delete restrict,
 journal_id uuid not null references finance.journal_entries(journal_id) on delete restrict,
 idempotency_key uuid not null unique,
 request_fingerprint text not null,
 receipt_accrual_amount numeric(20,4) not null check(receipt_accrual_amount>0),
 net_goods_invoice_amount numeric(20,4) not null check(net_goods_invoice_amount>=0),
 purchase_price_variance numeric(20,4) not null,
 recoverable_input_tax numeric(20,4) not null check(recoverable_input_tax>=0),
 nonrecoverable_input_tax numeric(20,4) not null check(nonrecoverable_input_tax>=0),
 freight_amount numeric(20,4) not null check(freight_amount>=0),
 actor_id uuid not null references identity.profiles(user_id) on delete restrict,
 created_at timestamptz not null default now(),
 constraint supplier_bill_grni_bill_uq unique(supplier_bill_id),
 constraint supplier_bill_grni_journal_uq unique(journal_id)
);

create or replace function finance.build_supplier_bill_grni_clearing_journal_draft(
 p_ledger_book_id uuid,p_supplier_bill_id uuid,p_journal_number varchar,
 p_exchange_rate numeric,p_input_tax_recoverable_amount numeric,p_idempotency_key uuid,p_actor_id uuid
) returns uuid language plpgsql security definer set search_path=''
as $$
declare
 b procurement.supplier_bills%rowtype;
 po procurement.purchase_orders%rowtype;
 old_event finance.supplier_bill_grni_clearing_events%rowtype;
 v_receipt_accrual numeric(20,4);
 v_goods_net numeric(20,4);
 v_recoverable numeric(20,4);
 v_nonrecoverable numeric(20,4);
 v_variance numeric(20,4);
 v_fingerprint text;
 v_lines jsonb;
 v_journal_id uuid;
 v_line_count integer;
begin
 if p_ledger_book_id is null or p_supplier_bill_id is null
   or nullif(btrim(p_journal_number),'') is null or p_exchange_rate is null or p_exchange_rate<=0
   or p_input_tax_recoverable_amount is null or p_input_tax_recoverable_amount<0
   or p_idempotency_key is null or p_actor_id is null then
  raise exception 'Complete supplier bill GRNI journal inputs are required';
 end if;
 if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;

 select * into b from procurement.supplier_bills where supplier_bill_id=p_supplier_bill_id for update;
 if not found or b.bill_status not in ('APPROVED','PARTIALLY_PAID','PAID')
   or b.voided_at is not null or b.approved_at is null then
  raise exception 'Only approved, non-voided supplier bills can clear GRNI';
 end if;
 select * into po from procurement.purchase_orders where purchase_order_id=b.purchase_order_id for update;
 if not found or po.supplier_organisation_id<>b.supplier_organisation_id or po.currency_code<>b.currency_code then
  raise exception 'Bill supplier and currency must match its purchase order';
 end if;
 if not exists(select 1 from finance.ledger_books lb where lb.ledger_book_id=p_ledger_book_id
   and lb.organisation_id=po.supplier_organisation_id and lb.book_status='ACTIVE') then
  raise exception 'Active ledger book must belong to the purchasing organisation';
 end if;

 select count(*) into v_line_count from procurement.supplier_bill_lines
 where supplier_bill_id=b.supplier_bill_id;
 if v_line_count=0
   or round((select coalesce(sum(billed_quantity*unit_price),0) from procurement.supplier_bill_lines where supplier_bill_id=b.supplier_bill_id),4)<>round(b.subtotal,4)
   or round((select coalesce(sum(discount_amount),0) from procurement.supplier_bill_lines where supplier_bill_id=b.supplier_bill_id),4)<>round(b.discount_total,4)
   or round((select coalesce(sum(tax_amount),0) from procurement.supplier_bill_lines where supplier_bill_id=b.supplier_bill_id),4)<>round(b.tax_total,4)
   or round((select coalesce(sum(freight_amount),0) from procurement.supplier_bill_lines where supplier_bill_id=b.supplier_bill_id),4)<>round(b.freight_total,4)
   or round(b.subtotal-b.discount_total+b.tax_total+b.freight_total,4)<>round(b.bill_total,4) then
  raise exception 'Supplier bill header totals do not reconcile to bill lines';
 end if;
 if p_input_tax_recoverable_amount>b.tax_total then raise exception 'Recoverable input tax exceeds supplier bill tax'; end if;

 if exists(
  select 1 from procurement.supplier_bill_lines bl
  join procurement.goods_receipt_lines grl on grl.goods_receipt_line_id=bl.goods_receipt_line_id
  join procurement.goods_receipts gr on gr.goods_receipt_id=grl.goods_receipt_id
  join procurement.purchase_order_lines pol on pol.purchase_order_line_id=bl.purchase_order_line_id
  left join lateral (
   select qil.accepted_quantity,qi.review_status
   from procurement.quality_inspection_lines qil
   join procurement.quality_inspections qi on qi.quality_inspection_id=qil.quality_inspection_id
   where qil.goods_receipt_line_id=grl.goods_receipt_line_id
   order by qi.reviewed_at desc nulls last,qi.created_at desc limit 1
  ) q on true
  where bl.supplier_bill_id=b.supplier_bill_id and (
   gr.purchase_order_id<>b.purchase_order_id or gr.supplier_organisation_id<>b.supplier_organisation_id
   or gr.receipt_status not in ('PARTIALLY_ACCEPTED','ACCEPTED')
   or grl.purchase_order_line_id<>bl.purchase_order_line_id or pol.purchase_order_id<>b.purchase_order_id
   or q.review_status<>'APPROVED' or q.accepted_quantity is null
   or coalesce((select sum(pbl.billed_quantity)
     from procurement.supplier_bill_lines pbl
     join procurement.supplier_bills pb on pb.supplier_bill_id=pbl.supplier_bill_id
     where pbl.goods_receipt_line_id=bl.goods_receipt_line_id
       and pb.supplier_bill_id<>b.supplier_bill_id
       and pb.bill_status in ('APPROVED','PARTIALLY_PAID','PAID') and pb.voided_at is null),0)
       +bl.billed_quantity>q.accepted_quantity
  )
 ) then raise exception 'Bill line fails PO, GRN, supplier, approved quality or accepted-quantity matching'; end if;

 select round(coalesce(sum(bl.billed_quantity*(r.receipt_value/nullif(r.receipt_quantity,0))),0),4)
 into v_receipt_accrual
 from procurement.supplier_bill_lines bl
 join procurement.goods_receipt_lines grl on grl.goods_receipt_line_id=bl.goods_receipt_line_id
 join lateral (
  select sum(ml.quantity) receipt_quantity,sum(ml.extended_value) receipt_value
  from inventory.inventory_movement_lines ml
  join inventory.inventory_movements im on im.inventory_movement_id=ml.inventory_movement_id
  where ml.goods_receipt_line_id=grl.goods_receipt_line_id
    and im.goods_receipt_id=grl.goods_receipt_id
    and im.movement_type='RECEIPT' and im.movement_status='POSTED'
    and ml.extended_value is not null
 ) r on r.receipt_quantity>0
 where bl.supplier_bill_id=b.supplier_bill_id;
 if v_receipt_accrual is null or v_receipt_accrual<=0 then
  raise exception 'No posted and valued receipt accrual found for this supplier bill';
 end if;

 v_goods_net:=round(b.subtotal-b.discount_total,4);
 v_recoverable:=round(p_input_tax_recoverable_amount,4);
 v_nonrecoverable:=round(b.tax_total-v_recoverable,4);
 v_variance:=round(v_goods_net-v_receipt_accrual,4);
 v_fingerprint:=md5(concat_ws('|',p_ledger_book_id::text,p_supplier_bill_id::text,
   p_journal_number,p_exchange_rate::text,v_recoverable::text));

 select * into old_event from finance.supplier_bill_grni_clearing_events
 where supplier_bill_id=b.supplier_bill_id for update;
 if found then
  if old_event.idempotency_key<>p_idempotency_key or old_event.request_fingerprint<>v_fingerprint then
   raise exception 'Supplier bill GRNI clearing already exists with different inputs';
  end if;
  return old_event.journal_id;
 end if;

 v_lines:=jsonb_build_array(
  jsonb_build_object('account_role_code','GOODS_RECEIVED_NOT_INVOICED',
   'description','Clear receipt accrual — supplier bill '||b.supplier_bill_number,'debit',v_receipt_accrual),
  jsonb_build_object('account_role_code','TRADE_PAYABLES',
   'description','Supplier payable — '||b.supplier_bill_number,'credit',b.bill_total)
 );
 if b.freight_total>0 then v_lines:=v_lines||jsonb_build_array(jsonb_build_object(
  'account_role_code','FREIGHT_IN','description','Inbound freight pending landed-cost allocation — '||b.supplier_bill_number,
  'debit',round(b.freight_total,4))); end if;
 if v_recoverable>0 then v_lines:=v_lines||jsonb_build_array(jsonb_build_object(
  'account_role_code','INPUT_TAX_RECOVERABLE','description','Recoverable input tax — '||b.supplier_bill_number,
  'debit',v_recoverable)); end if;
 if v_nonrecoverable>0 then v_lines:=v_lines||jsonb_build_array(jsonb_build_object(
  'account_role_code','INVENTORY','description','Non-recoverable tax capitalised to inventory — '||b.supplier_bill_number,
  'debit',v_nonrecoverable)); end if;
 if v_variance>0 then v_lines:=v_lines||jsonb_build_array(jsonb_build_object(
  'account_role_code','PURCHASE_PRICE_VARIANCE','description','Adverse purchase price variance — '||b.supplier_bill_number,
  'debit',v_variance));
 elsif v_variance<0 then v_lines:=v_lines||jsonb_build_array(jsonb_build_object(
  'account_role_code','PURCHASE_PRICE_VARIANCE','description','Favourable purchase price variance — '||b.supplier_bill_number,
  'credit',abs(v_variance))); end if;

 v_journal_id:=finance.build_subledger_journal_draft(
  p_ledger_book_id,'SUPPLIER_BILL',b.supplier_bill_id,'BILL_APPROVED_GRNI',
  p_journal_number,b.invoice_date,'Supplier bill GRNI clearing — '||b.supplier_bill_number,
  b.currency_code,p_exchange_rate,v_lines,p_idempotency_key,p_actor_id);

 insert into finance.supplier_bill_grni_clearing_events(
  supplier_bill_id,ledger_book_id,journal_id,idempotency_key,request_fingerprint,
  receipt_accrual_amount,net_goods_invoice_amount,purchase_price_variance,
  recoverable_input_tax,nonrecoverable_input_tax,freight_amount,actor_id
 ) values (b.supplier_bill_id,p_ledger_book_id,v_journal_id,p_idempotency_key,v_fingerprint,
  v_receipt_accrual,v_goods_net,v_variance,v_recoverable,v_nonrecoverable,b.freight_total,p_actor_id);
 return v_journal_id;
end $$;

alter table finance.supplier_bill_grni_clearing_events enable row level security;
revoke all on finance.supplier_bill_grni_clearing_events from public,anon,authenticated;
grant select,insert on finance.supplier_bill_grni_clearing_events to service_role;
revoke all on function finance.build_supplier_bill_grni_clearing_journal_draft(uuid,uuid,character varying,numeric,numeric,uuid,uuid)
 from public,anon,authenticated;
grant execute on function finance.build_supplier_bill_grni_clearing_journal_draft(uuid,uuid,character varying,numeric,numeric,uuid,uuid)
 to service_role;

commit;