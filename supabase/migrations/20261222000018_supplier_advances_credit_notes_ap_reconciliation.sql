-- MAEL FOODS Migration 0018: Supplier Advances, Credit Notes and AP Reconciliation
create table procurement.supplier_credit_notes (supplier_credit_note_id uuid not null default gen_random_uuid(),
  credit_note_number character varying(80) not null,
  supplier_credit_note_reference character varying(120) not null,
  supplier_organisation_id uuid not null,
  supplier_bill_id uuid not null,
  currency_code character varying(3) not null,
  credit_date date not null,
  credit_amount numeric(20,4) not null,
  credit_reason text not null,
  credit_status character varying(20) not null default 'SUBMITTED'::character varying,
  submitted_by uuid not null,
  submitted_at timestamp with time zone not null default now(),
  approved_by uuid,
  approved_at timestamp with time zone,
  voided_by uuid,
  voided_at timestamp with time zone,
  void_reason text,
  created_at timestamp with time zone not null default now(),
  constraint supplier_credit_notes_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint supplier_credit_notes_check CHECK ((((approved_by IS NULL) AND (approved_at IS NULL)) OR ((approved_by IS NOT NULL) AND (approved_at IS NOT NULL)))),
  constraint supplier_credit_notes_check1 CHECK ((((voided_by IS NULL) AND (voided_at IS NULL) AND (void_reason IS NULL)) OR ((voided_by IS NOT NULL) AND (voided_at IS NOT NULL) AND (NULLIF(btrim(void_reason), ''::text) IS NOT NULL)))),
  constraint supplier_credit_notes_credit_amount_check CHECK ((credit_amount > (0)::numeric)),
  constraint supplier_credit_notes_credit_note_number_key UNIQUE (credit_note_number),
  constraint supplier_credit_notes_credit_reason_check CHECK ((NULLIF(btrim(credit_reason), ''::text) IS NOT NULL)),
  constraint supplier_credit_notes_credit_status_check CHECK (((credit_status)::text = ANY ((ARRAY['SUBMITTED'::character varying, 'APPROVED'::character varying, 'PARTIALLY_APPLIED'::character varying, 'APPLIED'::character varying, 'VOID'::character varying])::text[]))),
  constraint supplier_credit_notes_currency_code_fkey FOREIGN KEY (currency_code) REFERENCES core.currencies(currency_code) ON DELETE RESTRICT,
  constraint supplier_credit_notes_pkey PRIMARY KEY (supplier_credit_note_id),
  constraint supplier_credit_notes_submitted_by_fkey FOREIGN KEY (submitted_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint supplier_credit_notes_supplier_bill_id_fkey FOREIGN KEY (supplier_bill_id) REFERENCES procurement.supplier_bills(supplier_bill_id) ON DELETE RESTRICT,
  constraint supplier_credit_notes_supplier_organisation_id_fkey FOREIGN KEY (supplier_organisation_id) REFERENCES org.organisations(organisation_id) ON DELETE RESTRICT,
  constraint supplier_credit_notes_supplier_organisation_id_supplier_cre_key UNIQUE (supplier_organisation_id, supplier_credit_note_reference),
  constraint supplier_credit_notes_voided_by_fkey FOREIGN KEY (voided_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT);

create table procurement.supplier_credit_note_events (supplier_credit_note_event_id uuid not null default gen_random_uuid(),
  supplier_credit_note_id uuid not null,
  event_type character varying(32) not null,
  event_data jsonb not null default '{}'::jsonb,
  actor_id uuid not null,
  occurred_at timestamp with time zone not null default now(),
  constraint supplier_credit_note_events_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint supplier_credit_note_events_pkey PRIMARY KEY (supplier_credit_note_event_id),
  constraint supplier_credit_note_events_supplier_credit_note_id_fkey FOREIGN KEY (supplier_credit_note_id) REFERENCES procurement.supplier_credit_notes(supplier_credit_note_id) ON DELETE RESTRICT);

create table finance.supplier_advance_allocations (supplier_advance_allocation_id uuid not null default gen_random_uuid(),
  supplier_payment_id uuid not null,
  supplier_bill_id uuid not null,
  allocated_amount numeric(20,4) not null,
  idempotency_key uuid not null,
  allocation_status character varying(16) not null default 'ACTIVE'::character varying,
  allocated_by uuid not null,
  allocated_at timestamp with time zone not null default now(),
  reversed_by uuid,
  reversed_at timestamp with time zone,
  reversal_reason text,
  constraint supplier_advance_allocations_allocated_amount_check CHECK ((allocated_amount > (0)::numeric)),
  constraint supplier_advance_allocations_allocated_by_fkey FOREIGN KEY (allocated_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint supplier_advance_allocations_allocation_status_check CHECK (((allocation_status)::text = ANY ((ARRAY['ACTIVE'::character varying, 'REVERSED'::character varying])::text[]))),
  constraint supplier_advance_allocations_check CHECK (((((allocation_status)::text = 'ACTIVE'::text) AND (reversed_by IS NULL) AND (reversed_at IS NULL) AND (reversal_reason IS NULL)) OR (((allocation_status)::text = 'REVERSED'::text) AND (reversed_by IS NOT NULL) AND (reversed_at IS NOT NULL) AND (NULLIF(btrim(reversal_reason), ''::text) IS NOT NULL)))),
  constraint supplier_advance_allocations_idempotency_key_key UNIQUE (idempotency_key),
  constraint supplier_advance_allocations_pkey PRIMARY KEY (supplier_advance_allocation_id),
  constraint supplier_advance_allocations_reversed_by_fkey FOREIGN KEY (reversed_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint supplier_advance_allocations_supplier_bill_id_fkey FOREIGN KEY (supplier_bill_id) REFERENCES procurement.supplier_bills(supplier_bill_id) ON DELETE RESTRICT,
  constraint supplier_advance_allocations_supplier_payment_id_fkey FOREIGN KEY (supplier_payment_id) REFERENCES finance.supplier_payments(supplier_payment_id) ON DELETE RESTRICT);

create table finance.supplier_credit_note_allocations (supplier_credit_note_allocation_id uuid not null default gen_random_uuid(),
  supplier_credit_note_id uuid not null,
  supplier_bill_id uuid not null,
  allocated_amount numeric(20,4) not null,
  idempotency_key uuid not null,
  allocation_status character varying(16) not null default 'ACTIVE'::character varying,
  allocated_by uuid not null,
  allocated_at timestamp with time zone not null default now(),
  reversed_by uuid,
  reversed_at timestamp with time zone,
  reversal_reason text,
  constraint supplier_credit_note_allocations_allocated_amount_check CHECK ((allocated_amount > (0)::numeric)),
  constraint supplier_credit_note_allocations_allocated_by_fkey FOREIGN KEY (allocated_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint supplier_credit_note_allocations_allocation_status_check CHECK (((allocation_status)::text = ANY ((ARRAY['ACTIVE'::character varying, 'REVERSED'::character varying])::text[]))),
  constraint supplier_credit_note_allocations_check CHECK (((((allocation_status)::text = 'ACTIVE'::text) AND (reversed_by IS NULL) AND (reversed_at IS NULL) AND (reversal_reason IS NULL)) OR (((allocation_status)::text = 'REVERSED'::text) AND (reversed_by IS NOT NULL) AND (reversed_at IS NOT NULL) AND (NULLIF(btrim(reversal_reason), ''::text) IS NOT NULL)))),
  constraint supplier_credit_note_allocations_idempotency_key_key UNIQUE (idempotency_key),
  constraint supplier_credit_note_allocations_pkey PRIMARY KEY (supplier_credit_note_allocation_id),
  constraint supplier_credit_note_allocations_reversed_by_fkey FOREIGN KEY (reversed_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint supplier_credit_note_allocations_supplier_bill_id_fkey FOREIGN KEY (supplier_bill_id) REFERENCES procurement.supplier_bills(supplier_bill_id) ON DELETE RESTRICT,
  constraint supplier_credit_note_allocations_supplier_credit_note_id_fkey FOREIGN KEY (supplier_credit_note_id) REFERENCES procurement.supplier_credit_notes(supplier_credit_note_id) ON DELETE RESTRICT);

CREATE INDEX supplier_advance_allocations_bill_idx ON finance.supplier_advance_allocations USING btree (supplier_bill_id) WHERE ((allocation_status)::text = 'ACTIVE'::text);
CREATE UNIQUE INDEX supplier_advance_allocations_idempotency_key_key ON finance.supplier_advance_allocations USING btree (idempotency_key);
CREATE INDEX supplier_advance_allocations_payment_idx ON finance.supplier_advance_allocations USING btree (supplier_payment_id) WHERE ((allocation_status)::text = 'ACTIVE'::text);
CREATE UNIQUE INDEX supplier_advance_allocations_pkey ON finance.supplier_advance_allocations USING btree (supplier_advance_allocation_id);
CREATE INDEX supplier_credit_note_allocations_bill_idx ON finance.supplier_credit_note_allocations USING btree (supplier_bill_id) WHERE ((allocation_status)::text = 'ACTIVE'::text);
CREATE UNIQUE INDEX supplier_credit_note_allocations_idempotency_key_key ON finance.supplier_credit_note_allocations USING btree (idempotency_key);
CREATE UNIQUE INDEX supplier_credit_note_allocations_pkey ON finance.supplier_credit_note_allocations USING btree (supplier_credit_note_allocation_id);
CREATE UNIQUE INDEX supplier_credit_note_events_pkey ON procurement.supplier_credit_note_events USING btree (supplier_credit_note_event_id);
CREATE INDEX supplier_credit_notes_bill_idx ON procurement.supplier_credit_notes USING btree (supplier_bill_id, credit_status);
CREATE UNIQUE INDEX supplier_credit_notes_credit_note_number_key ON procurement.supplier_credit_notes USING btree (credit_note_number);
CREATE UNIQUE INDEX supplier_credit_notes_pkey ON procurement.supplier_credit_notes USING btree (supplier_credit_note_id);
CREATE UNIQUE INDEX supplier_credit_notes_supplier_organisation_id_supplier_cre_key ON procurement.supplier_credit_notes USING btree (supplier_organisation_id, supplier_credit_note_reference);

CREATE OR REPLACE FUNCTION finance.apply_supplier_advance(p_supplier_payment_id uuid, p_supplier_bill_id uuid, p_amount numeric, p_idempotency_key uuid, p_actor_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare p finance.supplier_payments%rowtype; b procurement.supplier_bills%rowtype;
 v_used numeric(20,4); v_paid numeric(20,4); v_advance numeric(20,4); v_credit numeric(20,4); v_hold numeric(20,4); v_id uuid;
 v_old finance.supplier_advance_allocations%rowtype;
begin
 if p_idempotency_key is null or p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Idempotency key and valid actor required'; end if;
 select * into v_old from finance.supplier_advance_allocations where idempotency_key=p_idempotency_key;
 if found then
  if v_old.supplier_payment_id<>p_supplier_payment_id or v_old.supplier_bill_id<>p_supplier_bill_id or v_old.allocated_amount<>p_amount then raise exception 'Idempotency key reused with different allocation data'; end if;
  return v_old.supplier_advance_allocation_id;
 end if;
 select * into p from finance.supplier_payments where supplier_payment_id=p_supplier_payment_id for update;
 if not found or p.payment_status<>'PAID' or p.payment_purpose<>'SUPPLIER_ADVANCE' then raise exception 'A paid supplier advance is required'; end if;
 select * into b from procurement.supplier_bills where supplier_bill_id=p_supplier_bill_id for update;
 if not found or b.bill_status not in ('APPROVED','PARTIALLY_PAID','DISPUTED') or p.supplier_organisation_id<>b.supplier_organisation_id or p.currency_code<>b.currency_code then
  raise exception 'Advance and approved supplier bill must match supplier and currency';
 end if;
 select coalesce(sum(allocated_amount),0) into v_used from finance.supplier_advance_allocations where supplier_payment_id=p_supplier_payment_id and allocation_status='ACTIVE';
 select coalesce(sum(allocated_amount),0) into v_paid from finance.supplier_payment_allocations where supplier_bill_id=p_supplier_bill_id and allocation_status='ACTIVE';
 select coalesce(sum(allocated_amount),0) into v_advance from finance.supplier_advance_allocations where supplier_bill_id=p_supplier_bill_id and allocation_status='ACTIVE';
 select coalesce(sum(allocated_amount),0) into v_credit from finance.supplier_credit_note_allocations where supplier_bill_id=p_supplier_bill_id and allocation_status='ACTIVE';
 select coalesce(sum(hold_amount),0) into v_hold from procurement.supplier_bill_holds where supplier_bill_id=p_supplier_bill_id and hold_status='ACTIVE';
 if p_amount<=0 or v_used+p_amount>p.payment_amount then raise exception 'Advance allocation exceeds unapplied advance balance'; end if;
 if v_paid+v_advance+v_credit+p_amount>b.bill_total-v_hold then raise exception 'Advance allocation exceeds undisputed bill balance'; end if;
 insert into finance.supplier_advance_allocations(supplier_payment_id,supplier_bill_id,allocated_amount,idempotency_key,allocated_by)
 values(p_supplier_payment_id,p_supplier_bill_id,p_amount,p_idempotency_key,p_actor_id) returning supplier_advance_allocation_id into v_id;
 update procurement.supplier_bills set bill_status=case when v_hold>0 then 'DISPUTED' when v_paid+v_advance+v_credit+p_amount>=bill_total then 'PAID' else 'PARTIALLY_PAID' end,updated_at=now()
 where supplier_bill_id=p_supplier_bill_id;
 insert into finance.supplier_payment_events(supplier_payment_id,event_type,event_data,actor_id)
 values(p_supplier_payment_id,'ADVANCE_APPLIED',jsonb_build_object('bill_id',p_supplier_bill_id,'amount',p_amount,'allocation_id',v_id),p_actor_id);
 return v_id;
end $function$


CREATE OR REPLACE FUNCTION finance.apply_supplier_credit_note(p_supplier_credit_note_id uuid, p_amount numeric, p_idempotency_key uuid, p_actor_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c procurement.supplier_credit_notes%rowtype; b procurement.supplier_bills%rowtype;
 v_used numeric(20,4); v_paid numeric(20,4); v_advance numeric(20,4); v_credit numeric(20,4); v_hold numeric(20,4); v_id uuid;
 v_old finance.supplier_credit_note_allocations%rowtype;
begin
 if p_idempotency_key is null or p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Idempotency key and valid actor required'; end if;
 select * into v_old from finance.supplier_credit_note_allocations where idempotency_key=p_idempotency_key;
 if found then
  if v_old.supplier_credit_note_id<>p_supplier_credit_note_id or v_old.allocated_amount<>p_amount then raise exception 'Idempotency key reused with different credit allocation data'; end if;
  return v_old.supplier_credit_note_allocation_id;
 end if;
 select * into c from procurement.supplier_credit_notes where supplier_credit_note_id=p_supplier_credit_note_id for update;
 if not found or c.credit_status not in ('APPROVED','PARTIALLY_APPLIED') then raise exception 'Approved unapplied supplier credit note required'; end if;
 select * into b from procurement.supplier_bills where supplier_bill_id=c.supplier_bill_id for update;
 select coalesce(sum(allocated_amount),0) into v_used from finance.supplier_credit_note_allocations where supplier_credit_note_id=p_supplier_credit_note_id and allocation_status='ACTIVE';
 select coalesce(sum(allocated_amount),0) into v_paid from finance.supplier_payment_allocations where supplier_bill_id=b.supplier_bill_id and allocation_status='ACTIVE';
 select coalesce(sum(allocated_amount),0) into v_advance from finance.supplier_advance_allocations where supplier_bill_id=b.supplier_bill_id and allocation_status='ACTIVE';
 select coalesce(sum(allocated_amount),0) into v_credit from finance.supplier_credit_note_allocations where supplier_bill_id=b.supplier_bill_id and allocation_status='ACTIVE';
 select coalesce(sum(hold_amount),0) into v_hold from procurement.supplier_bill_holds where supplier_bill_id=b.supplier_bill_id and hold_status='ACTIVE';
 if p_amount<=0 or v_used+p_amount>c.credit_amount then raise exception 'Credit allocation exceeds unapplied credit note amount'; end if;
 if v_paid+v_advance+v_credit+p_amount>b.bill_total-v_hold then raise exception 'Credit allocation exceeds remaining undisputed bill balance'; end if;
 insert into finance.supplier_credit_note_allocations(supplier_credit_note_id,supplier_bill_id,allocated_amount,idempotency_key,allocated_by)
 values(p_supplier_credit_note_id,b.supplier_bill_id,p_amount,p_idempotency_key,p_actor_id) returning supplier_credit_note_allocation_id into v_id;
 update procurement.supplier_credit_notes set credit_status=case when v_used+p_amount>=credit_amount then 'APPLIED' else 'PARTIALLY_APPLIED' end
 where supplier_credit_note_id=p_supplier_credit_note_id;
 update procurement.supplier_bills set bill_status=case when v_hold>0 then 'DISPUTED' when v_paid+v_advance+v_credit+p_amount>=bill_total then 'PAID' else 'PARTIALLY_PAID' end,updated_at=now()
 where supplier_bill_id=b.supplier_bill_id;
 insert into procurement.supplier_credit_note_events(supplier_credit_note_id,event_type,event_data,actor_id)
 values(p_supplier_credit_note_id,'APPLIED',jsonb_build_object('amount',p_amount,'allocation_id',v_id),p_actor_id);
 return v_id;
end $function$


CREATE OR REPLACE FUNCTION finance.record_supplier_credit_note(p_credit_note_number character varying, p_supplier_reference character varying, p_supplier_bill_id uuid, p_credit_date date, p_credit_amount numeric, p_reason text, p_actor_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare b procurement.supplier_bills%rowtype; v_id uuid;
begin
 if p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
 if p_credit_amount<=0 or nullif(btrim(p_reason),'') is null then raise exception 'Positive credit amount and reason required'; end if;
 select * into b from procurement.supplier_bills where supplier_bill_id=p_supplier_bill_id for update;
 if not found or b.bill_status not in ('APPROVED','PARTIALLY_PAID','DISPUTED') then raise exception 'Credit note must reference an approved bill'; end if;
 insert into procurement.supplier_credit_notes(credit_note_number,supplier_credit_note_reference,supplier_organisation_id,supplier_bill_id,currency_code,credit_date,credit_amount,credit_reason,submitted_by)
 values(p_credit_note_number,p_supplier_reference,b.supplier_organisation_id,p_supplier_bill_id,b.currency_code,p_credit_date,p_credit_amount,p_reason,p_actor_id)
 returning supplier_credit_note_id into v_id;
 insert into procurement.supplier_credit_note_events(supplier_credit_note_id,event_type,event_data,actor_id)
 values(v_id,'SUBMITTED',jsonb_build_object('amount',p_credit_amount,'bill_id',p_supplier_bill_id),p_actor_id);
 return v_id;
end $function$


CREATE OR REPLACE FUNCTION finance.reverse_supplier_advance_allocation(p_allocation_id uuid, p_actor_id uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a finance.supplier_advance_allocations%rowtype; b procurement.supplier_bills%rowtype;
 v_paid numeric(20,4); v_advance numeric(20,4); v_credit numeric(20,4); v_hold numeric(20,4);
begin
 if p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id) or nullif(btrim(p_reason),'') is null then raise exception 'Valid actor and reversal reason required'; end if;
 select * into a from finance.supplier_advance_allocations where supplier_advance_allocation_id=p_allocation_id for update;
 if not found or a.allocation_status<>'ACTIVE' then raise exception 'Active advance allocation not found'; end if;
 select * into b from procurement.supplier_bills where supplier_bill_id=a.supplier_bill_id for update;
 update finance.supplier_advance_allocations set allocation_status='REVERSED',reversed_by=p_actor_id,reversed_at=now(),reversal_reason=p_reason where supplier_advance_allocation_id=p_allocation_id;
 select coalesce(sum(allocated_amount),0) into v_paid from finance.supplier_payment_allocations where supplier_bill_id=b.supplier_bill_id and allocation_status='ACTIVE';
 select coalesce(sum(allocated_amount),0) into v_advance from finance.supplier_advance_allocations where supplier_bill_id=b.supplier_bill_id and allocation_status='ACTIVE';
 select coalesce(sum(allocated_amount),0) into v_credit from finance.supplier_credit_note_allocations where supplier_bill_id=b.supplier_bill_id and allocation_status='ACTIVE';
 select coalesce(sum(hold_amount),0) into v_hold from procurement.supplier_bill_holds where supplier_bill_id=b.supplier_bill_id and hold_status='ACTIVE';
 update procurement.supplier_bills set bill_status=case when v_hold>0 then 'DISPUTED' when v_paid+v_advance+v_credit>=bill_total then 'PAID' when v_paid+v_advance+v_credit>0 then 'PARTIALLY_PAID' else 'APPROVED' end,updated_at=now()
 where supplier_bill_id=b.supplier_bill_id and bill_status<>'VOID';
 insert into finance.supplier_payment_events(supplier_payment_id,event_type,event_data,actor_id)
 values(a.supplier_payment_id,'ADVANCE_ALLOCATION_REVERSED',jsonb_build_object('bill_id',b.supplier_bill_id,'amount',a.allocated_amount,'reason',p_reason),p_actor_id);
end $function$


CREATE OR REPLACE FUNCTION finance.reverse_supplier_credit_note_allocation(p_allocation_id uuid, p_actor_id uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a finance.supplier_credit_note_allocations%rowtype; c procurement.supplier_credit_notes%rowtype; b procurement.supplier_bills%rowtype;
 v_paid numeric(20,4); v_advance numeric(20,4); v_credit numeric(20,4); v_hold numeric(20,4); v_note_used numeric(20,4);
begin
 if p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id) or nullif(btrim(p_reason),'') is null then raise exception 'Valid actor and reversal reason required'; end if;
 select * into a from finance.supplier_credit_note_allocations where supplier_credit_note_allocation_id=p_allocation_id for update;
 if not found or a.allocation_status<>'ACTIVE' then raise exception 'Active credit allocation not found'; end if;
 select * into c from procurement.supplier_credit_notes where supplier_credit_note_id=a.supplier_credit_note_id for update;
 select * into b from procurement.supplier_bills where supplier_bill_id=a.supplier_bill_id for update;
 update finance.supplier_credit_note_allocations set allocation_status='REVERSED',reversed_by=p_actor_id,reversed_at=now(),reversal_reason=p_reason where supplier_credit_note_allocation_id=p_allocation_id;
 select coalesce(sum(allocated_amount),0) into v_note_used from finance.supplier_credit_note_allocations where supplier_credit_note_id=c.supplier_credit_note_id and allocation_status='ACTIVE';
 update procurement.supplier_credit_notes set credit_status=case when v_note_used=0 then 'APPROVED' when v_note_used<credit_amount then 'PARTIALLY_APPLIED' else 'APPLIED' end where supplier_credit_note_id=c.supplier_credit_note_id and credit_status<>'VOID';
 select coalesce(sum(allocated_amount),0) into v_paid from finance.supplier_payment_allocations where supplier_bill_id=b.supplier_bill_id and allocation_status='ACTIVE';
 select coalesce(sum(allocated_amount),0) into v_advance from finance.supplier_advance_allocations where supplier_bill_id=b.supplier_bill_id and allocation_status='ACTIVE';
 select coalesce(sum(allocated_amount),0) into v_credit from finance.supplier_credit_note_allocations where supplier_bill_id=b.supplier_bill_id and allocation_status='ACTIVE';
 select coalesce(sum(hold_amount),0) into v_hold from procurement.supplier_bill_holds where supplier_bill_id=b.supplier_bill_id and hold_status='ACTIVE';
 update procurement.supplier_bills set bill_status=case when v_hold>0 then 'DISPUTED' when v_paid+v_advance+v_credit>=bill_total then 'PAID' when v_paid+v_advance+v_credit>0 then 'PARTIALLY_PAID' else 'APPROVED' end,updated_at=now()
 where supplier_bill_id=b.supplier_bill_id and bill_status<>'VOID';
 insert into procurement.supplier_credit_note_events(supplier_credit_note_id,event_type,event_data,actor_id)
 values(c.supplier_credit_note_id,'ALLOCATION_REVERSED',jsonb_build_object('allocation_id',p_allocation_id,'reason',p_reason),p_actor_id);
end $function$


CREATE OR REPLACE FUNCTION procurement.approve_supplier_credit_note(p_supplier_credit_note_id uuid, p_actor_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c procurement.supplier_credit_notes%rowtype; b procurement.supplier_bills%rowtype;
 v_paid numeric(20,4); v_advance numeric(20,4); v_credit numeric(20,4); v_hold numeric(20,4);
begin
 if p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
 select * into c from procurement.supplier_credit_notes where supplier_credit_note_id=p_supplier_credit_note_id for update;
 if not found or c.credit_status<>'SUBMITTED' then raise exception 'Only submitted credit notes can be approved'; end if;
 if c.submitted_by=p_actor_id then raise exception 'Submitter cannot approve own credit note'; end if;
 select * into b from procurement.supplier_bills where supplier_bill_id=c.supplier_bill_id for update;
 select coalesce(sum(allocated_amount),0) into v_paid from finance.supplier_payment_allocations where supplier_bill_id=b.supplier_bill_id and allocation_status='ACTIVE';
 select coalesce(sum(allocated_amount),0) into v_advance from finance.supplier_advance_allocations where supplier_bill_id=b.supplier_bill_id and allocation_status='ACTIVE';
 select coalesce(sum(allocated_amount),0) into v_credit from finance.supplier_credit_note_allocations where supplier_bill_id=b.supplier_bill_id and allocation_status='ACTIVE';
 select coalesce(sum(hold_amount),0) into v_hold from procurement.supplier_bill_holds where supplier_bill_id=b.supplier_bill_id and hold_status='ACTIVE';
 if c.credit_amount>greatest(b.bill_total-v_paid-v_advance-v_credit-v_hold,0) then raise exception 'Credit note exceeds remaining undisputed bill balance'; end if;
 update procurement.supplier_credit_notes set credit_status='APPROVED',approved_by=p_actor_id,approved_at=now() where supplier_credit_note_id=p_supplier_credit_note_id;
 insert into procurement.supplier_credit_note_events(supplier_credit_note_id,event_type,actor_id) values(p_supplier_credit_note_id,'APPROVED',p_actor_id);
end $function$


create or replace view finance.supplier_advance_balances as  SELECT p.supplier_payment_id,
    p.payment_number,
    p.supplier_organisation_id,
    p.currency_code,
    p.payment_amount,
    p.payment_date,
    p.payment_status,
    COALESCE(a.amount, 0::numeric)::numeric(20,4) AS applied_amount,
    GREATEST(p.payment_amount - COALESCE(a.amount, 0::numeric), 0::numeric)::numeric(20,4) AS unapplied_amount
   FROM finance.supplier_payments p
     LEFT JOIN LATERAL ( SELECT sum(x.allocated_amount) AS amount
           FROM finance.supplier_advance_allocations x
          WHERE x.supplier_payment_id = p.supplier_payment_id AND x.allocation_status::text = 'ACTIVE'::text) a ON true
  WHERE p.payment_purpose::text = 'SUPPLIER_ADVANCE'::text;;

create or replace view finance.supplier_ap_ageing as  SELECT supplier_organisation_id,
    currency_code,
    sum(total_outstanding)::numeric(20,4) AS total_outstanding,
    sum(
        CASE
            WHEN due_date IS NULL OR due_date >= CURRENT_DATE THEN total_outstanding
            ELSE 0::numeric
        END)::numeric(20,4) AS current_not_overdue,
    sum(
        CASE
            WHEN due_date < CURRENT_DATE AND (CURRENT_DATE - due_date) >= 1 AND (CURRENT_DATE - due_date) <= 30 THEN total_outstanding
            ELSE 0::numeric
        END)::numeric(20,4) AS overdue_1_30_days,
    sum(
        CASE
            WHEN due_date < CURRENT_DATE AND (CURRENT_DATE - due_date) >= 31 AND (CURRENT_DATE - due_date) <= 60 THEN total_outstanding
            ELSE 0::numeric
        END)::numeric(20,4) AS overdue_31_60_days,
    sum(
        CASE
            WHEN due_date < CURRENT_DATE AND (CURRENT_DATE - due_date) >= 61 AND (CURRENT_DATE - due_date) <= 90 THEN total_outstanding
            ELSE 0::numeric
        END)::numeric(20,4) AS overdue_61_90_days,
    sum(
        CASE
            WHEN due_date < CURRENT_DATE AND (CURRENT_DATE - due_date) > 90 THEN total_outstanding
            ELSE 0::numeric
        END)::numeric(20,4) AS overdue_over_90_days
   FROM finance.supplier_bill_balances
  WHERE total_outstanding > 0::numeric
  GROUP BY supplier_organisation_id, currency_code;;

create or replace view finance.supplier_bill_balances as  SELECT b.supplier_bill_id,
    b.supplier_bill_number,
    b.supplier_organisation_id,
    b.currency_code,
    b.invoice_date,
    b.due_date,
    b.bill_status,
    b.bill_total,
    COALESCE(pay.amount, 0::numeric)::numeric(20,4) AS paid_amount,
    COALESCE(holds.amount, 0::numeric)::numeric(20,4) AS held_amount,
    GREATEST(b.bill_total - COALESCE(pay.amount, 0::numeric) - COALESCE(adv.amount, 0::numeric) - COALESCE(cr.amount, 0::numeric) - COALESCE(holds.amount, 0::numeric), 0::numeric)::numeric(20,4) AS undisputed_outstanding,
    GREATEST(b.bill_total - COALESCE(pay.amount, 0::numeric) - COALESCE(adv.amount, 0::numeric) - COALESCE(cr.amount, 0::numeric), 0::numeric)::numeric(20,4) AS total_outstanding,
    COALESCE(adv.amount, 0::numeric)::numeric(20,4) AS applied_advance_amount,
    COALESCE(cr.amount, 0::numeric)::numeric(20,4) AS applied_credit_note_amount
   FROM procurement.supplier_bills b
     LEFT JOIN LATERAL ( SELECT sum(x.allocated_amount) AS amount
           FROM finance.supplier_payment_allocations x
          WHERE x.supplier_bill_id = b.supplier_bill_id AND x.allocation_status::text = 'ACTIVE'::text) pay ON true
     LEFT JOIN LATERAL ( SELECT sum(x.allocated_amount) AS amount
           FROM finance.supplier_advance_allocations x
          WHERE x.supplier_bill_id = b.supplier_bill_id AND x.allocation_status::text = 'ACTIVE'::text) adv ON true
     LEFT JOIN LATERAL ( SELECT sum(x.allocated_amount) AS amount
           FROM finance.supplier_credit_note_allocations x
          WHERE x.supplier_bill_id = b.supplier_bill_id AND x.allocation_status::text = 'ACTIVE'::text) cr ON true
     LEFT JOIN LATERAL ( SELECT sum(x.hold_amount) AS amount
           FROM procurement.supplier_bill_holds x
          WHERE x.supplier_bill_id = b.supplier_bill_id AND x.hold_status::text = 'ACTIVE'::text) holds ON true;;

create or replace view finance.supplier_credit_note_balances as  SELECT c.supplier_credit_note_id,
    c.credit_note_number,
    c.supplier_organisation_id,
    c.supplier_bill_id,
    c.currency_code,
    c.credit_amount,
    c.credit_date,
    c.credit_status,
    COALESCE(a.amount, 0::numeric)::numeric(20,4) AS applied_amount,
    GREATEST(c.credit_amount - COALESCE(a.amount, 0::numeric), 0::numeric)::numeric(20,4) AS unapplied_amount
   FROM procurement.supplier_credit_notes c
     LEFT JOIN LATERAL ( SELECT sum(x.allocated_amount) AS amount
           FROM finance.supplier_credit_note_allocations x
          WHERE x.supplier_credit_note_id = c.supplier_credit_note_id AND x.allocation_status::text = 'ACTIVE'::text) a ON true;;

alter table finance.supplier_advance_allocations enable row level security;
alter table procurement.supplier_credit_notes enable row level security;
alter table finance.supplier_credit_note_allocations enable row level security;
alter table procurement.supplier_credit_note_events enable row level security;
revoke all on finance.supplier_advance_allocations,procurement.supplier_credit_notes,finance.supplier_credit_note_allocations,procurement.supplier_credit_note_events,finance.supplier_advance_balances,finance.supplier_credit_note_balances,finance.supplier_ap_ageing from anon,authenticated;
grant select,insert,update,delete on finance.supplier_advance_allocations,procurement.supplier_credit_notes,finance.supplier_credit_note_allocations,procurement.supplier_credit_note_events to service_role;
grant select on finance.supplier_advance_balances,finance.supplier_credit_note_balances,finance.supplier_ap_ageing,finance.supplier_bill_balances to service_role;
revoke all on function finance.apply_supplier_advance(uuid,uuid,numeric,uuid,uuid),finance.reverse_supplier_advance_allocation(uuid,uuid,text),finance.record_supplier_credit_note(character varying,character varying,uuid,date,numeric,text,uuid),procurement.approve_supplier_credit_note(uuid,uuid),finance.apply_supplier_credit_note(uuid,numeric,uuid,uuid),finance.reverse_supplier_credit_note_allocation(uuid,uuid,text) from public,anon,authenticated;
grant execute on function finance.apply_supplier_advance(uuid,uuid,numeric,uuid,uuid),finance.reverse_supplier_advance_allocation(uuid,uuid,text),finance.record_supplier_credit_note(character varying,character varying,uuid,date,numeric,text,uuid),procurement.approve_supplier_credit_note(uuid,uuid),finance.apply_supplier_credit_note(uuid,numeric,uuid,uuid),finance.reverse_supplier_credit_note_allocation(uuid,uuid,text) to service_role;