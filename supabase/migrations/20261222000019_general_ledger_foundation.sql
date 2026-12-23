-- MAEL FOODS Migration 0019: General Ledger Foundation
create table finance.ledger_books (ledger_book_id uuid not null default gen_random_uuid(),
  organisation_id uuid not null,
  book_code character varying(30) not null,
  book_name character varying(120) not null,
  functional_currency_code character varying(3) not null,
  book_status character varying(16) not null default 'ACTIVE'::character varying,
  is_primary boolean not null default false,
  created_by uuid not null,
  created_at timestamp with time zone not null default now(),
  updated_at timestamp with time zone not null default now(),
  constraint ledger_books_book_status_check CHECK (((book_status)::text = ANY ((ARRAY['ACTIVE'::character varying, 'INACTIVE'::character varying])::text[]))),
  constraint ledger_books_created_by_fkey FOREIGN KEY (created_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint ledger_books_functional_currency_code_fkey FOREIGN KEY (functional_currency_code) REFERENCES core.currencies(currency_code) ON DELETE RESTRICT,
  constraint ledger_books_ledger_book_id_functional_currency_code_key UNIQUE (ledger_book_id, functional_currency_code),
  constraint ledger_books_organisation_id_book_code_key UNIQUE (organisation_id, book_code),
  constraint ledger_books_organisation_id_fkey FOREIGN KEY (organisation_id) REFERENCES org.organisations(organisation_id) ON DELETE RESTRICT,
  constraint ledger_books_pkey PRIMARY KEY (ledger_book_id));

create table finance.fiscal_periods (fiscal_period_id uuid not null default gen_random_uuid(),
  ledger_book_id uuid not null,
  period_code character varying(30) not null,
  period_name character varying(100) not null,
  start_date date not null,
  end_date date not null,
  period_status character varying(16) not null default 'OPEN'::character varying,
  closed_by uuid,
  closed_at timestamp with time zone,
  created_by uuid not null,
  created_at timestamp with time zone not null default now(),
  constraint fiscal_periods_check CHECK ((end_date >= start_date)),
  constraint fiscal_periods_check1 CHECK ((((closed_by IS NULL) AND (closed_at IS NULL)) OR ((closed_by IS NOT NULL) AND (closed_at IS NOT NULL)))),
  constraint fiscal_periods_closed_by_fkey FOREIGN KEY (closed_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint fiscal_periods_created_by_fkey FOREIGN KEY (created_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint fiscal_periods_fiscal_period_id_ledger_book_id_key UNIQUE (fiscal_period_id, ledger_book_id),
  constraint fiscal_periods_ledger_book_id_fkey FOREIGN KEY (ledger_book_id) REFERENCES finance.ledger_books(ledger_book_id) ON DELETE RESTRICT,
  constraint fiscal_periods_ledger_book_id_period_code_key UNIQUE (ledger_book_id, period_code),
  constraint fiscal_periods_period_status_check CHECK (((period_status)::text = ANY ((ARRAY['OPEN'::character varying, 'CLOSED'::character varying, 'LOCKED'::character varying])::text[]))),
  constraint fiscal_periods_pkey PRIMARY KEY (fiscal_period_id));

create table finance.chart_of_accounts (account_id uuid not null default gen_random_uuid(),
  ledger_book_id uuid not null,
  account_code character varying(30) not null,
  account_name character varying(140) not null,
  account_type character varying(16) not null,
  normal_balance character varying(6) not null,
  parent_account_id uuid,
  allow_posting boolean not null default true,
  is_control_account boolean not null default false,
  account_status character varying(16) not null default 'ACTIVE'::character varying,
  created_by uuid not null,
  created_at timestamp with time zone not null default now(),
  updated_at timestamp with time zone not null default now(),
  constraint chart_of_accounts_account_id_ledger_book_id_key UNIQUE (account_id, ledger_book_id),
  constraint chart_of_accounts_account_status_check CHECK (((account_status)::text = ANY ((ARRAY['ACTIVE'::character varying, 'INACTIVE'::character varying])::text[]))),
  constraint chart_of_accounts_account_type_check CHECK (((account_type)::text = ANY ((ARRAY['ASSET'::character varying, 'LIABILITY'::character varying, 'EQUITY'::character varying, 'REVENUE'::character varying, 'EXPENSE'::character varying])::text[]))),
  constraint chart_of_accounts_check CHECK (((parent_account_id IS NULL) OR (parent_account_id <> account_id))),
  constraint chart_of_accounts_check1 CHECK (((NOT is_control_account) OR (NOT allow_posting))),
  constraint chart_of_accounts_created_by_fkey FOREIGN KEY (created_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint chart_of_accounts_ledger_book_id_account_code_key UNIQUE (ledger_book_id, account_code),
  constraint chart_of_accounts_ledger_book_id_fkey FOREIGN KEY (ledger_book_id) REFERENCES finance.ledger_books(ledger_book_id) ON DELETE RESTRICT,
  constraint chart_of_accounts_normal_balance_check CHECK (((normal_balance)::text = ANY ((ARRAY['DEBIT'::character varying, 'CREDIT'::character varying])::text[]))),
  constraint chart_of_accounts_parent_account_id_ledger_book_id_fkey FOREIGN KEY (parent_account_id, ledger_book_id) REFERENCES finance.chart_of_accounts(account_id, ledger_book_id) ON DELETE RESTRICT,
  constraint chart_of_accounts_pkey PRIMARY KEY (account_id));

create table finance.journal_entries (journal_id uuid not null default gen_random_uuid(),
  ledger_book_id uuid not null,
  fiscal_period_id uuid not null,
  journal_number character varying(60) not null,
  journal_date date not null,
  journal_description text not null,
  journal_source character varying(24) not null default 'MANUAL'::character varying,
  external_reference character varying(120),
  journal_status character varying(16) not null default 'DRAFT'::character varying,
  reversal_of_journal_id uuid,
  reversal_reason text,
  created_by uuid not null,
  created_at timestamp with time zone not null default now(),
  submitted_by uuid,
  submitted_at timestamp with time zone,
  approved_by uuid,
  approved_at timestamp with time zone,
  posted_by uuid,
  posted_at timestamp with time zone,
  constraint journal_entries_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint journal_entries_check CHECK ((((submitted_by IS NULL) AND (submitted_at IS NULL)) OR ((submitted_by IS NOT NULL) AND (submitted_at IS NOT NULL)))),
  constraint journal_entries_check1 CHECK ((((approved_by IS NULL) AND (approved_at IS NULL)) OR ((approved_by IS NOT NULL) AND (approved_at IS NOT NULL)))),
  constraint journal_entries_check2 CHECK ((((posted_by IS NULL) AND (posted_at IS NULL)) OR ((posted_by IS NOT NULL) AND (posted_at IS NOT NULL)))),
  constraint journal_entries_check3 CHECK ((((reversal_of_journal_id IS NULL) AND (reversal_reason IS NULL)) OR ((reversal_of_journal_id IS NOT NULL) AND (NULLIF(btrim(reversal_reason), ''::text) IS NOT NULL)))),
  constraint journal_entries_created_by_fkey FOREIGN KEY (created_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint journal_entries_fiscal_period_id_ledger_book_id_fkey FOREIGN KEY (fiscal_period_id, ledger_book_id) REFERENCES finance.fiscal_periods(fiscal_period_id, ledger_book_id) ON DELETE RESTRICT,
  constraint journal_entries_journal_description_check CHECK ((NULLIF(btrim(journal_description), ''::text) IS NOT NULL)),
  constraint journal_entries_journal_id_ledger_book_id_key UNIQUE (journal_id, ledger_book_id),
  constraint journal_entries_journal_source_check CHECK (((journal_source)::text = ANY ((ARRAY['MANUAL'::character varying, 'OPENING'::character varying, 'REVERSAL'::character varying, 'SYSTEM_ADJUSTMENT'::character varying])::text[]))),
  constraint journal_entries_journal_status_check CHECK (((journal_status)::text = ANY ((ARRAY['DRAFT'::character varying, 'SUBMITTED'::character varying, 'APPROVED'::character varying, 'POSTED'::character varying, 'REVERSED'::character varying])::text[]))),
  constraint journal_entries_ledger_book_id_journal_number_key UNIQUE (ledger_book_id, journal_number),
  constraint journal_entries_pkey PRIMARY KEY (journal_id),
  constraint journal_entries_posted_by_fkey FOREIGN KEY (posted_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint journal_entries_reversal_of_journal_id_fkey FOREIGN KEY (reversal_of_journal_id) REFERENCES finance.journal_entries(journal_id) ON DELETE RESTRICT,
  constraint journal_entries_submitted_by_fkey FOREIGN KEY (submitted_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT);

create table finance.journal_lines (journal_line_id uuid not null default gen_random_uuid(),
  journal_id uuid not null,
  ledger_book_id uuid not null,
  line_number integer not null,
  account_id uuid not null,
  line_description text,
  debit_amount numeric(20,4) not null default 0,
  credit_amount numeric(20,4) not null default 0,
  original_currency_code character varying(3) not null,
  original_debit_amount numeric(20,4) not null default 0,
  original_credit_amount numeric(20,4) not null default 0,
  exchange_rate numeric(20,10) not null default 1,
  created_at timestamp with time zone not null default now(),
  constraint journal_lines_account_id_ledger_book_id_fkey FOREIGN KEY (account_id, ledger_book_id) REFERENCES finance.chart_of_accounts(account_id, ledger_book_id) ON DELETE RESTRICT,
  constraint journal_lines_check CHECK ((((debit_amount > (0)::numeric) AND (credit_amount = (0)::numeric)) OR ((credit_amount > (0)::numeric) AND (debit_amount = (0)::numeric)))),
  constraint journal_lines_check1 CHECK ((((original_debit_amount > (0)::numeric) AND (original_credit_amount = (0)::numeric)) OR ((original_credit_amount > (0)::numeric) AND (original_debit_amount = (0)::numeric)))),
  constraint journal_lines_credit_amount_check CHECK ((credit_amount >= (0)::numeric)),
  constraint journal_lines_debit_amount_check CHECK ((debit_amount >= (0)::numeric)),
  constraint journal_lines_exchange_rate_check CHECK ((exchange_rate > (0)::numeric)),
  constraint journal_lines_journal_id_ledger_book_id_fkey FOREIGN KEY (journal_id, ledger_book_id) REFERENCES finance.journal_entries(journal_id, ledger_book_id) ON DELETE RESTRICT,
  constraint journal_lines_journal_id_line_number_key UNIQUE (journal_id, line_number),
  constraint journal_lines_line_number_check CHECK ((line_number > 0)),
  constraint journal_lines_original_credit_amount_check CHECK ((original_credit_amount >= (0)::numeric)),
  constraint journal_lines_original_currency_code_fkey FOREIGN KEY (original_currency_code) REFERENCES core.currencies(currency_code) ON DELETE RESTRICT,
  constraint journal_lines_original_debit_amount_check CHECK ((original_debit_amount >= (0)::numeric)),
  constraint journal_lines_pkey PRIMARY KEY (journal_line_id));

create table finance.journal_post_requests (idempotency_key uuid not null,
  journal_id uuid not null,
  requested_by uuid not null,
  created_at timestamp with time zone not null default now(),
  constraint journal_post_requests_journal_id_fkey FOREIGN KEY (journal_id) REFERENCES finance.journal_entries(journal_id) ON DELETE RESTRICT,
  constraint journal_post_requests_journal_id_key UNIQUE (journal_id),
  constraint journal_post_requests_pkey PRIMARY KEY (idempotency_key),
  constraint journal_post_requests_requested_by_fkey FOREIGN KEY (requested_by) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT);

create table finance.journal_events (journal_event_id uuid not null default gen_random_uuid(),
  journal_id uuid not null,
  event_type character varying(32) not null,
  event_data jsonb not null default '{}'::jsonb,
  actor_id uuid not null,
  occurred_at timestamp with time zone not null default now(),
  constraint journal_events_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES identity.profiles(user_id) ON DELETE RESTRICT,
  constraint journal_events_journal_id_fkey FOREIGN KEY (journal_id) REFERENCES finance.journal_entries(journal_id) ON DELETE RESTRICT,
  constraint journal_events_pkey PRIMARY KEY (journal_event_id));

CREATE OR REPLACE FUNCTION finance.approve_journal(p_journal_id uuid, p_actor_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare j finance.journal_entries%rowtype;
begin
 if p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
 select * into j from finance.journal_entries where journal_id=p_journal_id for update;
 if not found or j.journal_status<>'SUBMITTED' then raise exception 'Only SUBMITTED journals can be approved'; end if;
 if j.submitted_by=p_actor_id or j.created_by=p_actor_id then raise exception 'Journal creator or submitter cannot approve the journal'; end if;
 update finance.journal_entries set journal_status='APPROVED',approved_by=p_actor_id,approved_at=now() where journal_id=p_journal_id;
 insert into finance.journal_events(journal_id,event_type,actor_id) values(p_journal_id,'APPROVED',p_actor_id);
end $function$


CREATE OR REPLACE FUNCTION finance.create_journal_reversal(p_original_journal_id uuid, p_reversal_number character varying, p_reversal_date date, p_actor_id uuid, p_reason text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare o finance.journal_entries%rowtype; p finance.fiscal_periods%rowtype; v_period_id uuid; v_new_id uuid;
begin
 if p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id) or nullif(btrim(p_reason),'') is null then
  raise exception 'Valid actor and reversal reason required';
 end if;
 select * into o from finance.journal_entries where journal_id=p_original_journal_id for update;
 if not found or o.journal_status<>'POSTED' then raise exception 'Only POSTED journals can be reversed'; end if;
 if exists(select 1 from finance.journal_entries where reversal_of_journal_id=p_original_journal_id) then raise exception 'A reversal journal already exists'; end if;
 select fiscal_period_id into v_period_id from finance.fiscal_periods
 where ledger_book_id=o.ledger_book_id and period_status='OPEN' and p_reversal_date between start_date and end_date;
 if v_period_id is null then raise exception 'Reversal date must fall in an OPEN period'; end if;
 insert into finance.journal_entries(ledger_book_id,fiscal_period_id,journal_number,journal_date,journal_description,journal_source,
  external_reference,reversal_of_journal_id,reversal_reason,created_by)
 values(o.ledger_book_id,v_period_id,p_reversal_number,p_reversal_date,'Reversal of '||o.journal_number,'REVERSAL',
  o.journal_number,p_original_journal_id,p_reason,p_actor_id) returning journal_id into v_new_id;
 insert into finance.journal_lines(journal_id,ledger_book_id,line_number,account_id,line_description,debit_amount,credit_amount,
  original_currency_code,original_debit_amount,original_credit_amount,exchange_rate)
 select v_new_id,l.ledger_book_id,l.line_number,l.account_id,'Reversal: '||coalesce(l.line_description,o.journal_description),
  l.credit_amount,l.debit_amount,l.original_currency_code,l.original_credit_amount,l.original_debit_amount,l.exchange_rate
 from finance.journal_lines l where l.journal_id=p_original_journal_id order by l.line_number;
 insert into finance.journal_events(journal_id,event_type,event_data,actor_id)
 values(v_new_id,'REVERSAL_CREATED',jsonb_build_object('original_journal_id',p_original_journal_id,'reason',p_reason),p_actor_id);
 return v_new_id;
end $function$


CREATE OR REPLACE FUNCTION finance.guard_journal_line_changes()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_journal_id uuid;
begin
 v_journal_id:=case when tg_op='DELETE' then old.journal_id else new.journal_id end;
 perform 1 from finance.journal_entries j where j.journal_id=v_journal_id and j.journal_status='DRAFT' for update;
 if not found then raise exception 'Journal lines can only be changed while the journal is DRAFT'; end if;
 if tg_op='DELETE' then return old; else return new; end if;
end $function$


CREATE OR REPLACE FUNCTION finance.post_journal(p_journal_id uuid, p_idempotency_key uuid, p_actor_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare j finance.journal_entries%rowtype; p finance.fiscal_periods%rowtype; old_id uuid;
 v_debits numeric(20,4); v_credits numeric(20,4);
begin
 if p_idempotency_key is null or p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Idempotency key and valid actor required'; end if;
 select journal_id into old_id from finance.journal_post_requests where idempotency_key=p_idempotency_key;
 if found then if old_id<>p_journal_id then raise exception 'Posting idempotency key belongs to another journal'; end if; return; end if;
 select * into j from finance.journal_entries where journal_id=p_journal_id for update;
 if not found or j.journal_status<>'APPROVED' then raise exception 'Only APPROVED journals can be posted'; end if;
 select * into p from finance.fiscal_periods where fiscal_period_id=j.fiscal_period_id for update;
 if p.period_status<>'OPEN' or j.journal_date not between p.start_date and p.end_date then raise exception 'Fiscal period is not OPEN for this journal date'; end if;
 select coalesce(sum(debit_amount),0),coalesce(sum(credit_amount),0) into v_debits,v_credits
 from finance.journal_lines where journal_id=p_journal_id;
 if v_debits<=0 or v_debits<>v_credits then raise exception 'Journal is not balanced'; end if;
 insert into finance.journal_post_requests(idempotency_key,journal_id,requested_by) values(p_idempotency_key,p_journal_id,p_actor_id);
 update finance.journal_entries set journal_status='POSTED',posted_by=p_actor_id,posted_at=now() where journal_id=p_journal_id;
 insert into finance.journal_events(journal_id,event_type,event_data,actor_id)
 values(p_journal_id,'POSTED',jsonb_build_object('debits',v_debits,'credits',v_credits),p_actor_id);
 if j.reversal_of_journal_id is not null then
  update finance.journal_entries set journal_status='REVERSED'
  where journal_id=j.reversal_of_journal_id and journal_status='POSTED';
  insert into finance.journal_events(journal_id,event_type,event_data,actor_id)
  values(j.reversal_of_journal_id,'REVERSAL_POSTED',jsonb_build_object('reversal_journal_id',p_journal_id),p_actor_id);
 end if;
end $function$


CREATE OR REPLACE FUNCTION finance.prevent_fiscal_period_overlap()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 perform 1 from finance.ledger_books where ledger_book_id=new.ledger_book_id for update;
 if exists(select 1 from finance.fiscal_periods p where p.ledger_book_id=new.ledger_book_id
  and p.fiscal_period_id is distinct from new.fiscal_period_id
  and daterange(p.start_date,p.end_date,'[]') && daterange(new.start_date,new.end_date,'[]')) then
  raise exception 'Fiscal periods for the same ledger book cannot overlap';
 end if;
 return new;
end $function$


CREATE OR REPLACE FUNCTION finance.submit_journal(p_journal_id uuid, p_actor_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare j finance.journal_entries%rowtype; p finance.fiscal_periods%rowtype; b finance.ledger_books%rowtype;
 v_count integer; v_debits numeric(20,4); v_credits numeric(20,4);
begin
 if p_actor_id is null or not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
 select * into j from finance.journal_entries where journal_id=p_journal_id for update;
 if not found or j.journal_status<>'DRAFT' then raise exception 'Only DRAFT journals can be submitted'; end if;
 select * into p from finance.fiscal_periods where fiscal_period_id=j.fiscal_period_id and ledger_book_id=j.ledger_book_id for update;
 select * into b from finance.ledger_books where ledger_book_id=j.ledger_book_id;
 if p.period_status<>'OPEN' or j.journal_date not between p.start_date and p.end_date then raise exception 'Journal date must fall within an OPEN fiscal period'; end if;
 if b.book_status<>'ACTIVE' then raise exception 'Ledger book is not active'; end if;
 select count(*),coalesce(sum(debit_amount),0),coalesce(sum(credit_amount),0)
 into v_count,v_debits,v_credits from finance.journal_lines where journal_id=p_journal_id;
 if v_count<2 or v_debits<=0 or v_debits<>v_credits then raise exception 'Journal requires at least two lines and equal positive debit and credit totals'; end if;
 if exists(select 1 from finance.journal_lines l join finance.chart_of_accounts a on a.account_id=l.account_id
  where l.journal_id=p_journal_id and (a.account_status<>'ACTIVE' or not a.allow_posting)) then
  raise exception 'Journal contains an inactive or non-posting account';
 end if;
 if exists(select 1 from finance.journal_lines l where l.journal_id=p_journal_id
  and (l.debit_amount<>round(l.original_debit_amount*l.exchange_rate,4)
    or l.credit_amount<>round(l.original_credit_amount*l.exchange_rate,4))) then
  raise exception 'Functional currency amounts do not reconcile to original amounts and exchange rates';
 end if;
 if exists(select 1 from finance.journal_lines l where l.journal_id=p_journal_id
  and l.original_currency_code=b.functional_currency_code
  and (l.exchange_rate<>1 or l.original_debit_amount<>l.debit_amount or l.original_credit_amount<>l.credit_amount)) then
  raise exception 'Functional currency lines must use an exchange rate of 1 and matching amounts';
 end if;
 update finance.journal_entries set journal_status='SUBMITTED',submitted_by=p_actor_id,submitted_at=now() where journal_id=p_journal_id;
 insert into finance.journal_events(journal_id,event_type,actor_id,event_data)
 values(p_journal_id,'SUBMITTED',p_actor_id,jsonb_build_object('debits',v_debits,'credits',v_credits));
end $function$


CREATE TRIGGER fiscal_period_no_overlap BEFORE INSERT OR UPDATE OF ledger_book_id, start_date, end_date ON finance.fiscal_periods FOR EACH ROW EXECUTE FUNCTION finance.prevent_fiscal_period_overlap();
CREATE TRIGGER journal_lines_draft_only BEFORE INSERT OR DELETE OR UPDATE ON finance.journal_lines FOR EACH ROW EXECUTE FUNCTION finance.guard_journal_line_changes();

CREATE INDEX chart_of_accounts_parent_idx ON finance.chart_of_accounts USING btree (ledger_book_id, parent_account_id);
CREATE INDEX fiscal_periods_date_idx ON finance.fiscal_periods USING btree (ledger_book_id, start_date, end_date);
CREATE INDEX journal_entries_period_idx ON finance.journal_entries USING btree (ledger_book_id, fiscal_period_id, journal_date);
CREATE INDEX journal_entries_status_idx ON finance.journal_entries USING btree (ledger_book_id, journal_status, journal_date);
CREATE INDEX journal_lines_account_idx ON finance.journal_lines USING btree (ledger_book_id, account_id, journal_id);
CREATE UNIQUE INDEX journal_one_reversal_per_original ON finance.journal_entries USING btree (reversal_of_journal_id) WHERE (reversal_of_journal_id IS NOT NULL);
CREATE UNIQUE INDEX ledger_books_one_primary_per_org ON finance.ledger_books USING btree (organisation_id) WHERE (is_primary AND ((book_status)::text = 'ACTIVE'::text));

create or replace view finance.general_ledger as  SELECT j.ledger_book_id,
    j.journal_id,
    j.journal_number,
    j.journal_date,
    j.journal_status,
    j.journal_source,
    l.journal_line_id,
    l.line_number,
    l.account_id,
    a.account_code,
    a.account_name,
    a.account_type,
    l.line_description,
    l.debit_amount,
    l.credit_amount,
    l.original_currency_code,
    l.original_debit_amount,
    l.original_credit_amount,
    l.exchange_rate
   FROM finance.journal_entries j
     JOIN finance.journal_lines l ON l.journal_id = j.journal_id
     JOIN finance.chart_of_accounts a ON a.account_id = l.account_id
  WHERE j.journal_status::text = ANY (ARRAY['POSTED'::character varying, 'REVERSED'::character varying]::text[]);;

create or replace view finance.trial_balance as  SELECT j.ledger_book_id,
    l.account_id,
    a.account_code,
    a.account_name,
    a.account_type,
    a.normal_balance,
    sum(l.debit_amount)::numeric(20,4) AS total_debits,
    sum(l.credit_amount)::numeric(20,4) AS total_credits,
    (sum(l.debit_amount) - sum(l.credit_amount))::numeric(20,4) AS net_debit_balance,
    (sum(l.credit_amount) - sum(l.debit_amount))::numeric(20,4) AS net_credit_balance
   FROM finance.journal_entries j
     JOIN finance.journal_lines l ON l.journal_id = j.journal_id
     JOIN finance.chart_of_accounts a ON a.account_id = l.account_id
  WHERE j.journal_status::text = ANY (ARRAY['POSTED'::character varying, 'REVERSED'::character varying]::text[])
  GROUP BY j.ledger_book_id, l.account_id, a.account_code, a.account_name, a.account_type, a.normal_balance;;

alter table finance.ledger_books enable row level security;
alter table finance.fiscal_periods enable row level security;
alter table finance.chart_of_accounts enable row level security;
alter table finance.journal_entries enable row level security;
alter table finance.journal_lines enable row level security;
alter table finance.journal_post_requests enable row level security;
alter table finance.journal_events enable row level security;
revoke all on finance.ledger_books,finance.fiscal_periods,finance.chart_of_accounts,finance.journal_entries,finance.journal_lines,finance.journal_post_requests,finance.journal_events,finance.general_ledger,finance.trial_balance from anon,authenticated;
grant select,insert,update,delete on finance.ledger_books,finance.fiscal_periods,finance.chart_of_accounts,finance.journal_entries,finance.journal_lines,finance.journal_post_requests,finance.journal_events to service_role;
grant select on finance.general_ledger,finance.trial_balance to service_role;
revoke all on function finance.prevent_fiscal_period_overlap(),finance.guard_journal_line_changes(),finance.submit_journal(uuid,uuid),finance.approve_journal(uuid,uuid),finance.post_journal(uuid,uuid,uuid),finance.create_journal_reversal(uuid,character varying,date,uuid,text) from public,anon,authenticated;
grant execute on function finance.submit_journal(uuid,uuid),finance.approve_journal(uuid,uuid),finance.post_journal(uuid,uuid,uuid),finance.create_journal_reversal(uuid,character varying,date,uuid,text) to service_role;