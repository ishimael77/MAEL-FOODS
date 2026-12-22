-- MAEL FOODS Migration 0017: Supplier Accounts Payable
create schema if not exists finance;
create table procurement.supplier_bills (supplier_bill_id uuid not null default gen_random_uuid(),
  supplier_bill_number character varying(80) not null,
  supplier_organisation_id uuid not null,
  purchase_order_id uuid not null,
  currency_code character varying(3) not null,
  supplier_invoice_number character varying(120) not null,
  invoice_date date not null,
  due_date date,
  bill_status character varying(24) not null default 'DRAFT'::character varying,
  subtotal numeric(20,4) not null default 0,
  discount_total numeric(20,4) not null default 0,
  tax_total numeric(20,4) not null default 0,
  freight_total numeric(20,4) not null default 0,
  bill_total numeric(20,4) not null default 0,
  submitted_at timestamp with time zone,
  submitted_by uuid,
  approved_at timestamp with time zone,
  approved_by uuid,
  created_by uuid not null,
  created_at timestamp with time zone not null default now(),
  updated_at timestamp with time zone not null default now(),
  voided_at timestamp with time zone,
  voided_by uuid,
  void_reason text,
  constraint supplier_bills_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint supplier_bills_bill_status_check CHECK (((bill_status)::text = ANY ((ARRAY['DRAFT'::character varying, 'SUBMITTED'::character varying, 'APPROVED'::character varying, 'PARTIALLY_PAID'::character varying, 'PAID'::character varying, 'DISPUTED'::character varying, 'VOID'::character varying])::text[]))),
  constraint supplier_bills_bill_total_check CHECK ((bill_total >= (0)::numeric)),
  constraint supplier_bills_check CHECK (((due_date IS NULL) OR (due_date >= invoice_date))),
  constraint supplier_bills_check1 CHECK ((bill_total = (((subtotal - discount_total) + tax_total) + freight_total))),
  constraint supplier_bills_check2 CHECK ((((approved_at IS NULL) AND (approved_by IS NULL)) OR ((approved_at IS NOT NULL) AND (approved_by IS NOT NULL)))),
  constraint supplier_bills_check3 CHECK ((((voided_at IS NULL) AND (voided_by IS NULL) AND (void_reason IS NULL)) OR ((voided_at IS NOT NULL) AND (voided_by IS NOT NULL) AND (NULLIF(btrim(void_reason), ''::text) IS NOT NULL)))),
  constraint supplier_bills_created_by_fkey FOREIGN KEY (created_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint supplier_bills_currency_code_fkey FOREIGN KEY (currency_code) REFERENCES core.currencies(currency_code) ON DELETE RESTRICT,
  constraint supplier_bills_discount_total_check CHECK ((discount_total >= (0)::numeric)),
  constraint supplier_bills_freight_total_check CHECK ((freight_total >= (0)::numeric)),
  constraint supplier_bills_pkey PRIMARY KEY (supplier_bill_id),
  constraint supplier_bills_purchase_order_id_fkey FOREIGN KEY (purchase_order_id) REFERENCES procurement.purchase_orders(purchase_order_id) ON DELETE RESTRICT,
  constraint supplier_bills_submitted_by_fkey FOREIGN KEY (submitted_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint supplier_bills_subtotal_check CHECK ((subtotal >= (0)::numeric)),
  constraint supplier_bills_supplier_bill_number_key UNIQUE (supplier_bill_number),
  constraint supplier_bills_supplier_organisation_id_fkey FOREIGN KEY (supplier_organisation_id) REFERENCES org.organisations(organisation_id) ON DELETE RESTRICT,
  constraint supplier_bills_supplier_organisation_id_supplier_invoice_nu_key UNIQUE (supplier_organisation_id, supplier_invoice_number),
  constraint supplier_bills_tax_total_check CHECK ((tax_total >= (0)::numeric)),
  constraint supplier_bills_voided_by_fkey FOREIGN KEY (voided_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT);

create table procurement.supplier_bill_lines (supplier_bill_line_id uuid not null default gen_random_uuid(),
  supplier_bill_id uuid not null,
  purchase_order_line_id uuid not null,
  goods_receipt_line_id uuid not null,
  line_number integer not null,
  billed_quantity numeric(20,6) not null,
  unit_price numeric(20,4) not null,
  discount_amount numeric(20,4) not null default 0,
  tax_amount numeric(20,4) not null default 0,
  freight_amount numeric(20,4) not null default 0,
  line_total numeric(20,4) not null,
  description_snapshot text not null,
  created_at timestamp with time zone not null default now(),
  constraint supplier_bill_lines_billed_quantity_check CHECK ((billed_quantity > (0)::numeric)),
  constraint supplier_bill_lines_check CHECK ((line_total = round(((((billed_quantity * unit_price) - discount_amount) + tax_amount) + freight_amount), 4))),
  constraint supplier_bill_lines_discount_amount_check CHECK ((discount_amount >= (0)::numeric)),
  constraint supplier_bill_lines_freight_amount_check CHECK ((freight_amount >= (0)::numeric)),
  constraint supplier_bill_lines_goods_receipt_line_id_fkey FOREIGN KEY (goods_receipt_line_id) REFERENCES procurement.goods_receipt_lines(goods_receipt_line_id) ON DELETE RESTRICT,
  constraint supplier_bill_lines_line_number_check CHECK ((line_number > 0)),
  constraint supplier_bill_lines_line_total_check CHECK ((line_total >= (0)::numeric)),
  constraint supplier_bill_lines_pkey PRIMARY KEY (supplier_bill_line_id),
  constraint supplier_bill_lines_purchase_order_line_id_fkey FOREIGN KEY (purchase_order_line_id) REFERENCES procurement.purchase_order_lines(purchase_order_line_id) ON DELETE RESTRICT,
  constraint supplier_bill_lines_supplier_bill_id_fkey FOREIGN KEY (supplier_bill_id) REFERENCES procurement.supplier_bills(supplier_bill_id) ON DELETE RESTRICT,
  constraint supplier_bill_lines_supplier_bill_id_goods_receipt_line_id_key UNIQUE (supplier_bill_id, goods_receipt_line_id),
  constraint supplier_bill_lines_supplier_bill_id_line_number_key UNIQUE (supplier_bill_id, line_number),
  constraint supplier_bill_lines_tax_amount_check CHECK ((tax_amount >= (0)::numeric)),
  constraint supplier_bill_lines_unit_price_check CHECK ((unit_price >= (0)::numeric)));

create table procurement.supplier_bill_holds (supplier_bill_hold_id uuid not null default gen_random_uuid(),
  supplier_bill_id uuid not null,
  hold_amount numeric(20,4) not null,
  currency_code character varying(3) not null,
  hold_reason text not null,
  hold_status character varying(16) not null default 'ACTIVE'::character varying,
  created_by uuid not null,
  created_at timestamp with time zone not null default now(),
  released_by uuid,
  released_at timestamp with time zone,
  release_reason text,
  constraint supplier_bill_holds_check CHECK (((((hold_status)::text = 'ACTIVE'::text) AND (released_by IS NULL) AND (released_at IS NULL) AND (release_reason IS NULL)) OR (((hold_status)::text = 'RELEASED'::text) AND (released_by IS NOT NULL) AND (released_at IS NOT NULL) AND (NULLIF(btrim(release_reason), ''::text) IS NOT NULL)))),
  constraint supplier_bill_holds_created_by_fkey FOREIGN KEY (created_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint supplier_bill_holds_currency_code_fkey FOREIGN KEY (currency_code) REFERENCES core.currencies(currency_code) ON DELETE RESTRICT,
  constraint supplier_bill_holds_hold_amount_check CHECK ((hold_amount > (0)::numeric)),
  constraint supplier_bill_holds_hold_reason_check CHECK ((NULLIF(btrim(hold_reason), ''::text) IS NOT NULL)),
  constraint supplier_bill_holds_hold_status_check CHECK (((hold_status)::text = ANY ((ARRAY['ACTIVE'::character varying, 'RELEASED'::character varying])::text[]))),
  constraint supplier_bill_holds_pkey PRIMARY KEY (supplier_bill_hold_id),
  constraint supplier_bill_holds_released_by_fkey FOREIGN KEY (released_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint supplier_bill_holds_supplier_bill_id_fkey FOREIGN KEY (supplier_bill_id) REFERENCES procurement.supplier_bills(supplier_bill_id) ON DELETE RESTRICT);

create table procurement.supplier_bill_events (supplier_bill_event_id uuid not null default gen_random_uuid(),
  supplier_bill_id uuid not null,
  event_type character varying(32) not null,
  event_data jsonb not null default '{}'::jsonb,
  actor_id uuid not null,
  occurred_at timestamp with time zone not null default now(),
  constraint supplier_bill_events_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint supplier_bill_events_pkey PRIMARY KEY (supplier_bill_event_id),
  constraint supplier_bill_events_supplier_bill_id_fkey FOREIGN KEY (supplier_bill_id) REFERENCES procurement.supplier_bills(supplier_bill_id) ON DELETE RESTRICT);

create table finance.supplier_payments (supplier_payment_id uuid not null default gen_random_uuid(),
  payment_number character varying(80) not null,
  supplier_organisation_id uuid not null,
  currency_code character varying(3) not null,
  payment_amount numeric(20,4) not null,
  payment_method character varying(24) not null,
  payment_reference character varying(160),
  payment_date date not null,
  payment_status character varying(16) not null default 'RECORDED'::character varying,
  payment_purpose character varying(20) not null default 'BILL_SETTLEMENT'::character varying,
  requested_by uuid not null,
  approved_by uuid,
  approved_at timestamp with time zone,
  paid_by uuid,
  paid_at timestamp with time zone,
  notes text,
  created_at timestamp with time zone not null default now(),
  constraint supplier_payments_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint supplier_payments_check CHECK ((((approved_by IS NULL) AND (approved_at IS NULL)) OR ((approved_by IS NOT NULL) AND (approved_at IS NOT NULL)))),
  constraint supplier_payments_check1 CHECK ((((paid_by IS NULL) AND (paid_at IS NULL)) OR ((paid_by IS NOT NULL) AND (paid_at IS NOT NULL)))),
  constraint supplier_payments_currency_code_fkey FOREIGN KEY (currency_code) REFERENCES core.currencies(currency_code) ON DELETE RESTRICT,
  constraint supplier_payments_paid_by_fkey FOREIGN KEY (paid_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint supplier_payments_payment_amount_check CHECK ((payment_amount > (0)::numeric)),
  constraint supplier_payments_payment_method_check CHECK (((payment_method)::text = ANY ((ARRAY['CASH'::character varying, 'BANK_TRANSFER'::character varying, 'MOBILE_MONEY'::character varying, 'CARD'::character varying, 'CHEQUE'::character varying, 'OTHER'::character varying])::text[]))),
  constraint supplier_payments_payment_number_key UNIQUE (payment_number),
  constraint supplier_payments_payment_purpose_check CHECK (((payment_purpose)::text = ANY ((ARRAY['BILL_SETTLEMENT'::character varying, 'SUPPLIER_ADVANCE'::character varying])::text[]))),
  constraint supplier_payments_payment_status_check CHECK (((payment_status)::text = ANY ((ARRAY['RECORDED'::character varying, 'APPROVED'::character varying, 'PAID'::character varying, 'VOID'::character varying])::text[]))),
  constraint supplier_payments_pkey PRIMARY KEY (supplier_payment_id),
  constraint supplier_payments_requested_by_fkey FOREIGN KEY (requested_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint supplier_payments_supplier_organisation_id_fkey FOREIGN KEY (supplier_organisation_id) REFERENCES org.organisations(organisation_id) ON DELETE RESTRICT);

create table finance.supplier_payment_allocations (supplier_payment_allocation_id uuid not null default gen_random_uuid(),
  supplier_payment_id uuid not null,
  supplier_bill_id uuid not null,
  allocated_amount numeric(20,4) not null,
  allocation_status character varying(16) not null default 'ACTIVE'::character varying,
  allocated_by uuid not null,
  allocated_at timestamp with time zone not null default now(),
  reversed_by uuid,
  reversed_at timestamp with time zone,
  reversal_reason text,
  constraint supplier_payment_allocations_allocated_amount_check CHECK ((allocated_amount > (0)::numeric)),
  constraint supplier_payment_allocations_allocated_by_fkey FOREIGN KEY (allocated_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint supplier_payment_allocations_allocation_status_check CHECK (((allocation_status)::text = ANY ((ARRAY['ACTIVE'::character varying, 'REVERSED'::character varying])::text[]))),
  constraint supplier_payment_allocations_check CHECK (((((allocation_status)::text = 'ACTIVE'::text) AND (reversed_by IS NULL) AND (reversed_at IS NULL) AND (reversal_reason IS NULL)) OR (((allocation_status)::text = 'REVERSED'::text) AND (reversed_by IS NOT NULL) AND (reversed_at IS NOT NULL) AND (NULLIF(btrim(reversal_reason), ''::text) IS NOT NULL)))),
  constraint supplier_payment_allocations_pkey PRIMARY KEY (supplier_payment_allocation_id),
  constraint supplier_payment_allocations_reversed_by_fkey FOREIGN KEY (reversed_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint supplier_payment_allocations_supplier_bill_id_fkey FOREIGN KEY (supplier_bill_id) REFERENCES procurement.supplier_bills(supplier_bill_id) ON DELETE RESTRICT,
  constraint supplier_payment_allocations_supplier_payment_id_fkey FOREIGN KEY (supplier_payment_id) REFERENCES finance.supplier_payments(supplier_payment_id) ON DELETE RESTRICT);

create table finance.supplier_payment_requests (idempotency_key uuid not null,
  supplier_payment_id uuid not null,
  requested_by uuid not null,
  created_at timestamp with time zone not null default now(),
  constraint supplier_payment_requests_pkey PRIMARY KEY (idempotency_key),
  constraint supplier_payment_requests_requested_by_fkey FOREIGN KEY (requested_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint supplier_payment_requests_supplier_payment_id_fkey FOREIGN KEY (supplier_payment_id) REFERENCES finance.supplier_payments(supplier_payment_id) ON DELETE RESTRICT,
  constraint supplier_payment_requests_supplier_payment_id_key UNIQUE (supplier_payment_id));

create table finance.supplier_payment_events (supplier_payment_event_id uuid not null default gen_random_uuid(),
  supplier_payment_id uuid not null,
  event_type character varying(32) not null,
  event_data jsonb not null default '{}'::jsonb,
  actor_id uuid not null,
  occurred_at timestamp with time zone not null default now(),
  constraint supplier_payment_events_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint supplier_payment_events_pkey PRIMARY KEY (supplier_payment_event_id),
  constraint supplier_payment_events_supplier_payment_id_fkey FOREIGN KEY (supplier_payment_id) REFERENCES finance.supplier_payments(supplier_payment_id) ON DELETE RESTRICT);

CREATE OR REPLACE FUNCTION finance.allocate_supplier_payment(p_supplier_payment_id uuid, p_supplier_bill_id uuid, p_amount numeric, p_actor_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare p finance.supplier_payments%rowtype; b procurement.supplier_bills%rowtype; paid numeric(20,4); used numeric(20,4); held numeric(20,4); id uuid;
begin
 if p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
 select * into p from finance.supplier_payments where supplier_payment_id=p_supplier_payment_id for update;
 if not found then raise exception 'Supplier payment not found'; end if;
 select * into b from procurement.supplier_bills where supplier_bill_id=p_supplier_bill_id for update;
 if not found then raise exception 'Supplier bill not found'; end if;
 if p.payment_status<>'PAID' or p.payment_purpose<>'BILL_SETTLEMENT' or b.bill_status not in ('APPROVED','PARTIALLY_PAID','DISPUTED')
  or p.supplier_organisation_id<>b.supplier_organisation_id or p.currency_code<>b.currency_code then raise exception 'Payment and bill must match and payment must be paid'; end if;
 select coalesce(sum(allocated_amount),0) into used from finance.supplier_payment_allocations where supplier_payment_id=p_supplier_payment_id and allocation_status='ACTIVE';
 if p_amount<=0 or used+p_amount>p.payment_amount then raise exception 'Allocation exceeds unallocated payment balance'; end if;
 select coalesce(sum(allocated_amount),0) into paid from finance.supplier_payment_allocations where supplier_bill_id=p_supplier_bill_id and allocation_status='ACTIVE';
 select coalesce(sum(hold_amount),0) into held from procurement.supplier_bill_holds where supplier_bill_id=p_supplier_bill_id and hold_status='ACTIVE';
 if paid+p_amount>b.bill_total-held then raise exception 'Allocation exceeds undisputed unpaid bill balance'; end if;
 insert into finance.supplier_payment_allocations(supplier_payment_id,supplier_bill_id,allocated_amount,allocated_by)
 values(p_supplier_payment_id,p_supplier_bill_id,p_amount,p_actor_id) returning supplier_payment_allocation_id into id;
 select coalesce(sum(allocated_amount),0) into paid from finance.supplier_payment_allocations where supplier_bill_id=p_supplier_bill_id and allocation_status='ACTIVE';
 update procurement.supplier_bills set bill_status=case when held>0 then 'DISPUTED' when paid>=bill_total then 'PAID' else 'PARTIALLY_PAID' end,updated_at=now()
 where supplier_bill_id=p_supplier_bill_id;
 insert into finance.supplier_payment_events(supplier_payment_id,event_type,event_data,actor_id)
 values(p_supplier_payment_id,'ALLOCATED',jsonb_build_object('bill_id',p_supplier_bill_id,'amount',p_amount),p_actor_id);
 return id;
end $function$


CREATE OR REPLACE FUNCTION finance.approve_supplier_payment(p_supplier_payment_id uuid, p_actor_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare p finance.supplier_payments%rowtype;
begin
 if p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
 select * into p from finance.supplier_payments where supplier_payment_id=p_supplier_payment_id for update;
 if not found or p.payment_status<>'RECORDED' then raise exception 'Only recorded payments can be approved'; end if;
 if p.requested_by=p_actor_id then raise exception 'Requester cannot approve own payment'; end if;
 update finance.supplier_payments set payment_status='APPROVED',approved_by=p_actor_id,approved_at=now() where supplier_payment_id=p_supplier_payment_id;
 insert into finance.supplier_payment_events(supplier_payment_id,event_type,actor_id) values(p_supplier_payment_id,'APPROVED',p_actor_id);
end $function$


CREATE OR REPLACE FUNCTION finance.mark_supplier_payment_paid(p_supplier_payment_id uuid, p_actor_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare p finance.supplier_payments%rowtype;
begin
 if p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
 select * into p from finance.supplier_payments where supplier_payment_id=p_supplier_payment_id for update;
 if not found or p.payment_status<>'APPROVED' then raise exception 'Only approved payments can be marked paid'; end if;
 if p.approved_by=p_actor_id then raise exception 'Payment approver cannot execute the payment'; end if;
 update finance.supplier_payments set payment_status='PAID',paid_by=p_actor_id,paid_at=now() where supplier_payment_id=p_supplier_payment_id;
 insert into finance.supplier_payment_events(supplier_payment_id,event_type,actor_id) values(p_supplier_payment_id,'PAID',p_actor_id);
end $function$


CREATE OR REPLACE FUNCTION finance.record_supplier_payment(p_payment_number character varying, p_idempotency_key uuid, p_supplier_organisation_id uuid, p_currency_code character varying, p_payment_amount numeric, p_payment_method character varying, p_payment_reference character varying, p_payment_date date, p_payment_purpose character varying, p_actor_id uuid, p_notes text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare id uuid; old finance.supplier_payments%rowtype;
begin
 if p_idempotency_key is null or p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Idempotency key and valid actor required'; end if;
 select sp.* into old from finance.supplier_payment_requests q join finance.supplier_payments sp using(supplier_payment_id) where q.idempotency_key=p_idempotency_key;
 if found then
  if old.payment_number<>p_payment_number or old.supplier_organisation_id<>p_supplier_organisation_id or old.currency_code<>p_currency_code
   or old.payment_amount<>p_payment_amount or old.payment_method<>p_payment_method or old.payment_reference is distinct from p_payment_reference
   or old.payment_date<>p_payment_date or old.payment_purpose<>p_payment_purpose then raise exception 'Idempotency key reused with different payment data'; end if;
  return old.supplier_payment_id;
 end if;
 insert into finance.supplier_payments(payment_number,supplier_organisation_id,currency_code,payment_amount,payment_method,
  payment_reference,payment_date,payment_purpose,requested_by,notes)
 values(p_payment_number,p_supplier_organisation_id,p_currency_code,p_payment_amount,p_payment_method,p_payment_reference,p_payment_date,p_payment_purpose,p_actor_id,p_notes)
 returning supplier_payment_id into id;
 insert into finance.supplier_payment_requests values(p_idempotency_key,id,p_actor_id,now());
 insert into finance.supplier_payment_events(supplier_payment_id,event_type,event_data,actor_id)
 values(id,'RECORDED',jsonb_build_object('amount',p_payment_amount,'purpose',p_payment_purpose),p_actor_id);
 return id;
end $function$


CREATE OR REPLACE FUNCTION procurement.approve_supplier_bill(p_supplier_bill_id uuid, p_actor_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare b procurement.supplier_bills%rowtype;
begin
 if p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
 select * into b from procurement.supplier_bills where supplier_bill_id=p_supplier_bill_id for update;
 if not found or b.bill_status<>'SUBMITTED' then raise exception 'Only submitted bills can be approved'; end if;
 if b.submitted_by=p_actor_id then raise exception 'Submitter cannot approve own bill'; end if;
 update procurement.supplier_bills set bill_status='APPROVED',approved_by=p_actor_id,approved_at=now(),updated_at=now() where supplier_bill_id=p_supplier_bill_id;
 insert into procurement.supplier_bill_events(supplier_bill_id,event_type,actor_id) values(p_supplier_bill_id,'APPROVED',p_actor_id);
end $function$


CREATE OR REPLACE FUNCTION procurement.place_supplier_bill_hold(p_supplier_bill_id uuid, p_hold_amount numeric, p_reason text, p_actor_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare b procurement.supplier_bills%rowtype; active numeric(20,4); allocated numeric(20,4); id uuid;
begin
 if p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
 select * into b from procurement.supplier_bills where supplier_bill_id=p_supplier_bill_id for update;
 if not found or b.bill_status not in ('APPROVED','PARTIALLY_PAID','DISPUTED') then raise exception 'Only approved bills can be held'; end if;
 select coalesce(sum(hold_amount),0) into active from procurement.supplier_bill_holds where supplier_bill_id=p_supplier_bill_id and hold_status='ACTIVE';
 select coalesce(sum(allocated_amount),0) into allocated from finance.supplier_payment_allocations where supplier_bill_id=p_supplier_bill_id and allocation_status='ACTIVE';
 if p_hold_amount<=0 or active+p_hold_amount>b.bill_total-allocated then raise exception 'Hold exceeds unpaid bill balance'; end if;
 insert into procurement.supplier_bill_holds(supplier_bill_id,hold_amount,currency_code,hold_reason,created_by)
 values(p_supplier_bill_id,p_hold_amount,b.currency_code,p_reason,p_actor_id) returning supplier_bill_hold_id into id;
 update procurement.supplier_bills set bill_status='DISPUTED',updated_at=now() where supplier_bill_id=p_supplier_bill_id;
 insert into procurement.supplier_bill_events(supplier_bill_id,event_type,event_data,actor_id)
 values(p_supplier_bill_id,'AMOUNT_HELD',jsonb_build_object('amount',p_hold_amount,'reason',p_reason),p_actor_id);
 return id;
end $function$


CREATE OR REPLACE FUNCTION procurement.release_supplier_bill_hold(p_supplier_bill_hold_id uuid, p_actor_id uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare h procurement.supplier_bill_holds%rowtype; b procurement.supplier_bills%rowtype; allocated numeric(20,4);
begin
 if p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
 select * into h from procurement.supplier_bill_holds where supplier_bill_hold_id=p_supplier_bill_hold_id for update;
 if not found or h.hold_status<>'ACTIVE' then raise exception 'Active hold not found'; end if;
 select * into b from procurement.supplier_bills where supplier_bill_id=h.supplier_bill_id for update;
 update procurement.supplier_bill_holds set hold_status='RELEASED',released_by=p_actor_id,released_at=now(),release_reason=p_reason
 where supplier_bill_hold_id=p_supplier_bill_hold_id;
 select coalesce(sum(allocated_amount),0) into allocated from finance.supplier_payment_allocations where supplier_bill_id=b.supplier_bill_id and allocation_status='ACTIVE';
 if not exists(select 1 from procurement.supplier_bill_holds where supplier_bill_id=b.supplier_bill_id and hold_status='ACTIVE') then
  update procurement.supplier_bills set bill_status=case when allocated>=bill_total then 'PAID' when allocated>0 then 'PARTIALLY_PAID' else 'APPROVED' end,updated_at=now()
  where supplier_bill_id=b.supplier_bill_id and bill_status='DISPUTED';
 end if;
 insert into procurement.supplier_bill_events(supplier_bill_id,event_type,event_data,actor_id)
 values(b.supplier_bill_id,'HOLD_RELEASED',jsonb_build_object('hold_id',p_supplier_bill_hold_id,'reason',p_reason),p_actor_id);
end $function$


CREATE OR REPLACE FUNCTION procurement.submit_supplier_bill(p_supplier_bill_id uuid, p_actor_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare b procurement.supplier_bills%rowtype; x record; accepted numeric(20,6); billed numeric(20,6);
declare po_price numeric(20,4); total numeric(20,4); sub numeric(20,4); disc numeric(20,4); tax numeric(20,4); freight numeric(20,4);
begin
 if p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
 select * into b from procurement.supplier_bills where supplier_bill_id=p_supplier_bill_id for update;
 if not found or b.bill_status<>'DRAFT' then raise exception 'Bill must be DRAFT'; end if;
 if not exists(select 1 from procurement.supplier_bill_lines where supplier_bill_id=p_supplier_bill_id) then raise exception 'Bill requires at least one line'; end if;
 for x in select l.*,p.ordered_quantity,p.unit_price po_unit_price from procurement.supplier_bill_lines l
   join procurement.purchase_order_lines p on p.purchase_order_line_id=l.purchase_order_line_id
   where l.supplier_bill_id=p_supplier_bill_id
 loop
   select coalesce(sum(d.disposition_quantity),0) into accepted
   from procurement.goods_receipt_lines gr
   join procurement.quality_inspection_lines q on q.goods_receipt_line_id=gr.goods_receipt_line_id
   join procurement.quality_dispositions d on d.inspection_line_id=q.inspection_line_id
   where gr.purchase_order_line_id=x.purchase_order_line_id and d.disposition_type='ACCEPT'
     and d.disposition_status in ('AUTHORISED','APPLIED');
   select coalesce(sum(l.billed_quantity),0) into billed
   from procurement.supplier_bill_lines l join procurement.supplier_bills sb on sb.supplier_bill_id=l.supplier_bill_id
   where l.purchase_order_line_id=x.purchase_order_line_id and (sb.bill_status not in ('DRAFT','VOID') or sb.supplier_bill_id=p_supplier_bill_id);
   if billed>least(accepted,x.ordered_quantity) then raise exception 'Cumulative billed quantity exceeds accepted quantity or ordered quantity for PO line %',x.purchase_order_line_id; end if;
   if x.unit_price<>x.po_unit_price then raise exception 'Price variance requires an approved PO amendment before bill submission'; end if;
 end loop;
 select coalesce(sum(line_total),0),coalesce(sum(billed_quantity*unit_price),0),
   coalesce(sum(discount_amount),0),coalesce(sum(tax_amount),0),coalesce(sum(freight_amount),0)
 into total,sub,disc,tax,freight from procurement.supplier_bill_lines where supplier_bill_id=p_supplier_bill_id;
 update procurement.supplier_bills set subtotal=sub,discount_total=disc,tax_total=tax,freight_total=freight,
   bill_total=total,bill_status='SUBMITTED',submitted_at=now(),submitted_by=p_actor_id,updated_at=now()
 where supplier_bill_id=p_supplier_bill_id;
 insert into procurement.supplier_bill_events(supplier_bill_id,event_type,event_data,actor_id)
 values(p_supplier_bill_id,'SUBMITTED',jsonb_build_object('bill_total',total,'currency_code',b.currency_code),p_actor_id);
end $function$


CREATE OR REPLACE FUNCTION procurement.validate_supplier_bill_line()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare b procurement.supplier_bills%rowtype; p procurement.purchase_order_lines%rowtype;
declare r procurement.goods_receipt_lines%rowtype; g procurement.goods_receipts%rowtype;
begin
 select * into b from procurement.supplier_bills where supplier_bill_id=new.supplier_bill_id for update;
 if not found or b.bill_status<>'DRAFT' then raise exception 'Bill lines may only be changed on a DRAFT bill'; end if;
 select * into p from procurement.purchase_order_lines where purchase_order_line_id=new.purchase_order_line_id;
 select * into r from procurement.goods_receipt_lines where goods_receipt_line_id=new.goods_receipt_line_id;
 select * into g from procurement.goods_receipts where goods_receipt_id=r.goods_receipt_id;
 if p.purchase_order_id<>b.purchase_order_id or r.purchase_order_line_id<>p.purchase_order_line_id
   or g.supplier_organisation_id<>b.supplier_organisation_id or g.receipt_status not in ('PARTIALLY_ACCEPTED','ACCEPTED','PARTIALLY_REJECTED')
   or not exists(select 1 from procurement.quality_inspection_lines q
     join procurement.quality_inspections i on i.quality_inspection_id=q.quality_inspection_id
     join procurement.quality_dispositions d on d.inspection_line_id=q.inspection_line_id
     where q.goods_receipt_line_id=r.goods_receipt_line_id and i.goods_receipt_id=g.goods_receipt_id
       and d.disposition_type='ACCEPT' and d.disposition_status in ('AUTHORISED','APPLIED')) then
   raise exception 'Bill line must match the supplier PO and an authorised accepted goods receipt line';
 end if;
 return new;
end $function$


CREATE TRIGGER supplier_bill_line_validate BEFORE INSERT OR UPDATE ON procurement.supplier_bill_lines FOR EACH ROW EXECUTE FUNCTION procurement.validate_supplier_bill_line();

create or replace view finance.supplier_bill_balances as  SELECT b.supplier_bill_id,
    b.supplier_bill_number,
    b.supplier_organisation_id,
    b.currency_code,
    b.invoice_date,
    b.due_date,
    b.bill_status,
    b.bill_total,
    COALESCE(a.amount, 0::numeric)::numeric(20,4) AS paid_amount,
    COALESCE(h.amount, 0::numeric)::numeric(20,4) AS held_amount,
    GREATEST(b.bill_total - COALESCE(a.amount, 0::numeric) - COALESCE(h.amount, 0::numeric), 0::numeric)::numeric(20,4) AS undisputed_outstanding,
    GREATEST(b.bill_total - COALESCE(a.amount, 0::numeric), 0::numeric)::numeric(20,4) AS total_outstanding
   FROM procurement.supplier_bills b
     LEFT JOIN LATERAL ( SELECT sum(x.allocated_amount) AS amount
           FROM finance.supplier_payment_allocations x
          WHERE x.supplier_bill_id = b.supplier_bill_id AND x.allocation_status::text = 'ACTIVE'::text) a ON true
     LEFT JOIN LATERAL ( SELECT sum(x.hold_amount) AS amount
           FROM procurement.supplier_bill_holds x
          WHERE x.supplier_bill_id = b.supplier_bill_id AND x.hold_status::text = 'ACTIVE'::text) h ON true;;

alter table procurement.supplier_bills enable row level security;
alter table procurement.supplier_bill_lines enable row level security;
alter table procurement.supplier_bill_holds enable row level security;
alter table procurement.supplier_bill_events enable row level security;
alter table finance.supplier_payments enable row level security;
alter table finance.supplier_payment_allocations enable row level security;
alter table finance.supplier_payment_requests enable row level security;
alter table finance.supplier_payment_events enable row level security;
revoke all on procurement.supplier_bills,procurement.supplier_bill_lines,procurement.supplier_bill_holds,procurement.supplier_bill_events from anon,authenticated;
revoke all on finance.supplier_payments,finance.supplier_payment_allocations,finance.supplier_payment_requests,finance.supplier_payment_events,finance.supplier_bill_balances from anon,authenticated;
grant usage on schema procurement,finance to service_role;
grant select,insert,update,delete on procurement.supplier_bills,procurement.supplier_bill_lines,procurement.supplier_bill_holds,procurement.supplier_bill_events to service_role;
grant select,insert,update,delete on finance.supplier_payments,finance.supplier_payment_allocations,finance.supplier_payment_requests,finance.supplier_payment_events to service_role;
grant select on finance.supplier_bill_balances to service_role;
revoke all on function procurement.validate_supplier_bill_line() from public,anon,authenticated;
revoke all on function procurement.submit_supplier_bill(uuid,uuid),procurement.approve_supplier_bill(uuid,uuid),finance.record_supplier_payment(varchar,uuid,uuid,varchar,numeric,varchar,varchar,date,varchar,uuid,text),finance.approve_supplier_payment(uuid,uuid),finance.mark_supplier_payment_paid(uuid,uuid),finance.allocate_supplier_payment(uuid,uuid,numeric,uuid),procurement.place_supplier_bill_hold(uuid,numeric,text,uuid),procurement.release_supplier_bill_hold(uuid,uuid,text) from public,anon,authenticated;
grant execute on function procurement.submit_supplier_bill(uuid,uuid),procurement.approve_supplier_bill(uuid,uuid),finance.record_supplier_payment(varchar,uuid,uuid,varchar,numeric,varchar,varchar,date,varchar,uuid,text),finance.approve_supplier_payment(uuid,uuid),finance.mark_supplier_payment_paid(uuid,uuid),finance.allocate_supplier_payment(uuid,uuid,numeric,uuid),procurement.place_supplier_bill_hold(uuid,numeric,text,uuid),procurement.release_supplier_bill_hold(uuid,uuid,text) to service_role;

-- Supporting indexes
CREATE INDEX supplier_bill_holds_idx ON procurement.supplier_bill_holds USING btree (supplier_bill_id) WHERE ((hold_status)::text = 'ACTIVE'::text);
CREATE INDEX supplier_bills_due_idx ON procurement.supplier_bills USING btree (supplier_organisation_id, due_date) WHERE ((bill_status)::text <> ALL ((ARRAY['PAID'::character varying, 'VOID'::character varying])::text[]));
CREATE INDEX supplier_payment_allocations_bill_idx ON finance.supplier_payment_allocations USING btree (supplier_bill_id) WHERE ((allocation_status)::text = 'ACTIVE'::text);
