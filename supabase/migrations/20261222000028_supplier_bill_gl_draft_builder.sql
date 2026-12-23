-- MAEL FOODS Migration 0028: Supplier Bill GL Draft Builder
-- Purchase cost, freight and non-recoverable tax are capitalised to inventory.
-- Recoverable tax is an explicit input, not an assumed tax treatment.
create table finance.supplier_bill_gl_build_events (
 event_id uuid primary key default gen_random_uuid(),
 supplier_bill_id uuid not null references procurement.supplier_bills(supplier_bill_id) on delete restrict,
 journal_id uuid not null references finance.journal_entries(journal_id) on delete restrict,
 event_type varchar(24) not null check(event_type='DRAFT_BUILT'),
 actor_id uuid not null references identity.profiles(user_id) on delete restrict,
 event_data jsonb not null default '{}'::jsonb,
 occurred_at timestamptz not null default now(),
 unique(journal_id), unique(supplier_bill_id)
);
create or replace function finance.build_supplier_bill_journal_draft(
 p_ledger_book_id uuid,p_supplier_bill_id uuid,p_journal_number varchar,
 p_exchange_rate numeric,p_input_tax_recoverable_amount numeric,p_idempotency_key uuid,p_actor_id uuid
) returns uuid language plpgsql security definer set search_path=''
as $$
declare
 b procurement.supplier_bills%rowtype; po procurement.purchase_orders%rowtype;
 jid uuid; existing finance.subledger_journal_build_requests%rowtype; lines jsonb;
 n integer; sub numeric(20,4); disc numeric(20,4); tax numeric(20,4); freight numeric(20,4);
 inv_cost numeric(20,4); recoverable numeric(20,4); nonrecoverable numeric(20,4);
begin
 if p_ledger_book_id is null or p_supplier_bill_id is null or nullif(btrim(p_journal_number),'') is null
 or p_exchange_rate is null or p_exchange_rate<=0 or p_input_tax_recoverable_amount is null
 or p_input_tax_recoverable_amount<0 or p_idempotency_key is null or p_actor_id is null then
 raise exception 'Required bill journal inputs are missing or invalid'; end if;
 if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
 select * into b from procurement.supplier_bills where supplier_bill_id=p_supplier_bill_id for update;
 if not found or b.bill_status not in ('APPROVED','PARTIALLY_PAID','PAID') or b.voided_at is not null or b.approved_at is null then
 raise exception 'Only approved, non-voided supplier bills can be journalised'; end if;
 select * into po from procurement.purchase_orders where purchase_order_id=b.purchase_order_id for update;
 if not found or po.supplier_organisation_id<>b.supplier_organisation_id or po.currency_code<>b.currency_code then
 raise exception 'Bill supplier and currency must match its purchase order'; end if;
 if not exists(select 1 from finance.ledger_books lb where lb.ledger_book_id=p_ledger_book_id
 and lb.organisation_id=po.supplier_organisation_id and lb.book_status='ACTIVE') then
 raise exception 'Active ledger book must belong to purchasing organisation'; end if;
 select count(*),coalesce(sum(round(bl.billed_quantity*bl.unit_price,4)),0),
 coalesce(sum(bl.discount_amount),0),coalesce(sum(bl.tax_amount),0),coalesce(sum(bl.freight_amount),0)
 into n,sub,disc,tax,freight from procurement.supplier_bill_lines bl where bl.supplier_bill_id=b.supplier_bill_id;
 if n=0 or round(sub,4)<>round(b.subtotal,4) or round(disc,4)<>round(b.discount_total,4)
 or round(tax,4)<>round(b.tax_total,4) or round(freight,4)<>round(b.freight_total,4)
 or round(b.subtotal-b.discount_total+b.tax_total+b.freight_total,4)<>round(b.bill_total,4) then
 raise exception 'Supplier bill header totals do not reconcile to bill lines'; end if;
 if p_input_tax_recoverable_amount>b.tax_total then raise exception 'Recoverable tax exceeds bill tax'; end if;
 -- Require the PO and GRN links to agree, and the latest quality review to be approved.
 -- Cumulative approved bill quantities cannot exceed the latest accepted quantity.
 if exists(
  select 1 from procurement.supplier_bill_lines bl
  join procurement.goods_receipt_lines grl on grl.goods_receipt_line_id=bl.goods_receipt_line_id
  join procurement.goods_receipts gr on gr.goods_receipt_id=grl.goods_receipt_id
  join procurement.purchase_order_lines pol on pol.purchase_order_line_id=bl.purchase_order_line_id
  left join lateral (
   select qil.accepted_quantity,qi.review_status from procurement.quality_inspection_lines qil
   join procurement.quality_inspections qi on qi.quality_inspection_id=qil.quality_inspection_id
   where qil.goods_receipt_line_id=grl.goods_receipt_line_id
   order by qi.reviewed_at desc nulls last,qi.created_at desc limit 1
  ) q on true
  where bl.supplier_bill_id=b.supplier_bill_id and (
   gr.purchase_order_id<>b.purchase_order_id or gr.supplier_organisation_id<>b.supplier_organisation_id
   or gr.receipt_status not in ('PARTIALLY_ACCEPTED','ACCEPTED')
   or grl.purchase_order_line_id<>bl.purchase_order_line_id or pol.purchase_order_id<>b.purchase_order_id
   or q.review_status<>'APPROVED' or q.accepted_quantity is null
   or coalesce((select sum(pbl.billed_quantity) from procurement.supplier_bill_lines pbl
    join procurement.supplier_bills pb on pb.supplier_bill_id=pbl.supplier_bill_id
    where pbl.goods_receipt_line_id=bl.goods_receipt_line_id and pb.supplier_bill_id<>b.supplier_bill_id
    and pb.bill_status in ('APPROVED','PARTIALLY_PAID','PAID') and pb.voided_at is null),0)+bl.billed_quantity>q.accepted_quantity
  )
 ) then raise exception 'Bill line fails PO, GRN, supplier, approved quality or accepted-quantity matching'; end if;
 select * into existing from finance.subledger_journal_build_requests where ledger_book_id=p_ledger_book_id
 and source_type='SUPPLIER_BILL' and source_id=b.supplier_bill_id and event_code='BILL_APPROVED' for update;
 if found then
  if existing.idempotency_key<>p_idempotency_key then raise exception 'Supplier bill already journalised with another idempotency key'; end if;
  return existing.journal_id;
 end if;
 recoverable:=round(p_input_tax_recoverable_amount,4);
 nonrecoverable:=round(b.tax_total-recoverable,4);
 inv_cost:=round(b.subtotal-b.discount_total+b.freight_total+nonrecoverable,4);
 if inv_cost<0 or round(inv_cost+recoverable,4)<>round(b.bill_total,4) then
 raise exception 'Supplier bill accounting allocation does not reconcile'; end if;
 lines:=jsonb_build_array(
  jsonb_build_object('account_role_code','INVENTORY','description','Supplier purchase cost, inbound freight and non-recoverable tax — '||b.supplier_bill_number,'debit',inv_cost),
  jsonb_build_object('account_role_code','TRADE_PAYABLES','description','Supplier payable — '||b.supplier_bill_number,'credit',b.bill_total));
 if recoverable>0 then lines:=lines||jsonb_build_array(jsonb_build_object(
  'account_role_code','INPUT_TAX_RECOVERABLE','description','Recoverable input tax — '||b.supplier_bill_number,'debit',recoverable)); end if;
 jid:=finance.build_subledger_journal_draft(p_ledger_book_id,'SUPPLIER_BILL',b.supplier_bill_id,'BILL_APPROVED',
 p_journal_number,b.invoice_date,'Approved supplier bill '||b.supplier_bill_number,b.currency_code,
 p_exchange_rate,lines,p_idempotency_key,p_actor_id);
 insert into finance.supplier_bill_gl_build_events(supplier_bill_id,journal_id,event_type,actor_id,event_data)
 values(b.supplier_bill_id,jid,'DRAFT_BUILT',p_actor_id,jsonb_build_object(
 'bill_total',b.bill_total,'inventory_cost',inv_cost,'recoverable_input_tax',recoverable,
 'capitalised_nonrecoverable_tax',nonrecoverable,'currency_code',b.currency_code,
 'exchange_rate',p_exchange_rate,'match_control','PO + GRN + latest approved quality inspection'));
 return jid;
end $$;
alter table finance.supplier_bill_gl_build_events enable row level security;
revoke all on finance.supplier_bill_gl_build_events from public,anon,authenticated;
grant select,insert on finance.supplier_bill_gl_build_events to service_role;
revoke all on function finance.build_supplier_bill_journal_draft(uuid,uuid,character varying,numeric,numeric,uuid,uuid) from public,anon,authenticated;
grant execute on function finance.build_supplier_bill_journal_draft(uuid,uuid,character varying,numeric,numeric,uuid,uuid) to service_role;