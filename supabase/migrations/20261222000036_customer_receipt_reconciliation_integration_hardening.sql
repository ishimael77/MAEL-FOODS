-- MAEL FOODS | Migration 0036
-- Integrate customer receipt matches into the common reconciliation completion test
-- and prevent cross-subledger overmatching of a statement transaction.

create or replace view finance.bank_reconciliation_unmatched_statement_lines as
select r.reconciliation_id,t.bank_transaction_id,t.transaction_date,
       t.transaction_description,t.transaction_direction,t.amount,t.currency_code
from finance.bank_reconciliations r
join finance.bank_accounts a on a.bank_account_id=r.bank_account_id
join finance.bank_statement_imports i on i.bank_account_id=a.bank_account_id
 and i.import_status='VALIDATED'
 and i.period_start<=r.period_end and i.period_end>=r.period_start
join finance.bank_statement_transactions t on t.statement_import_id=i.statement_import_id
 and t.transaction_date between r.period_start and r.period_end
where
  (coalesce((select sum(m.matched_amount) from finance.bank_reconciliation_matches m
      where m.reconciliation_id=r.reconciliation_id and m.bank_transaction_id=t.bank_transaction_id
        and m.match_status='MATCHED'),0)
   + coalesce((select sum(cm.matched_amount) from finance.customer_receipt_reconciliation_matches cm
      where cm.reconciliation_id=r.reconciliation_id and cm.bank_transaction_id=t.bank_transaction_id
        and cm.match_status='MATCHED'),0)) < t.amount
  and not exists(select 1 from finance.bank_reconciliation_exceptions e
    where e.reconciliation_id=r.reconciliation_id and e.bank_transaction_id=t.bank_transaction_id
      and e.resolution_status='RESOLVED');

create or replace function finance.match_customer_receipt_settlement_to_bank_transaction(
  p_reconciliation_id uuid,
  p_customer_receipt_settlement_id uuid,
  p_bank_transaction_id uuid,
  p_matched_amount numeric,
  p_idempotency_key uuid,
  p_actor_id uuid
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare
  v_rec finance.bank_reconciliations%rowtype;
  v_account finance.bank_accounts%rowtype;
  v_txn finance.bank_statement_transactions%rowtype;
  v_import finance.bank_statement_imports%rowtype;
  v_settlement finance.customer_receipt_settlements%rowtype;
  v_payment sales.customer_payments%rowtype;
  v_journal finance.journal_entries%rowtype;
  v_existing finance.customer_receipt_reconciliation_matches%rowtype;
  v_match_id uuid;
  v_used_settlement numeric(20,4);
  v_used_transaction numeric(20,4);
begin
  if p_reconciliation_id is null or p_customer_receipt_settlement_id is null
    or p_bank_transaction_id is null or p_matched_amount is null or p_matched_amount<=0
    or p_idempotency_key is null or p_actor_id is null then
    raise exception 'Reconciliation, settlement, statement transaction, positive matched amount, idempotency key and actor are required';
  end if;
  if not exists(select 1 from identity.profiles where user_id=p_actor_id) then raise exception 'Valid actor required'; end if;
  select * into v_existing from finance.customer_receipt_reconciliation_matches
    where idempotency_key=p_idempotency_key for update;
  if found then
    if v_existing.reconciliation_id<>p_reconciliation_id
      or v_existing.customer_receipt_settlement_id<>p_customer_receipt_settlement_id
      or v_existing.bank_transaction_id<>p_bank_transaction_id
      or v_existing.matched_amount<>p_matched_amount then
      raise exception 'Idempotency key reused with different reconciliation inputs';
    end if;
    return v_existing.customer_receipt_reconciliation_match_id;
  end if;
  select * into v_rec from finance.bank_reconciliations
    where reconciliation_id=p_reconciliation_id for update;
  if not found or v_rec.reconciliation_status<>'OPEN' then raise exception 'Only an open reconciliation can accept matches'; end if;
  select * into v_account from finance.bank_accounts
    where bank_account_id=v_rec.bank_account_id and is_active for update;
  if not found then raise exception 'Active bank/cash account required'; end if;
  select * into v_txn from finance.bank_statement_transactions
    where bank_transaction_id=p_bank_transaction_id for update;
  if not found then raise exception 'Statement transaction not found'; end if;
  select * into v_import from finance.bank_statement_imports where statement_import_id=v_txn.statement_import_id;
  if not found or v_import.bank_account_id<>v_account.bank_account_id
    or v_import.import_status<>'VALIDATED'
    or v_txn.transaction_date not between v_rec.period_start and v_rec.period_end then
    raise exception 'Validated statement transaction must belong to this account and reconciliation period';
  end if;
  if v_txn.transaction_direction<>'CREDIT' or v_txn.currency_code<>v_account.currency_code then
    raise exception 'Customer receipt settlement must match an incoming credit in the account currency';
  end if;
  select * into v_settlement from finance.customer_receipt_settlements
    where customer_receipt_settlement_id=p_customer_receipt_settlement_id for update;
  if not found or v_settlement.settlement_status not in ('JOURNAL_DRAFTED','SETTLED')
    or v_settlement.bank_account_id<>v_account.bank_account_id
    or v_settlement.currency_code<>v_account.currency_code
    or v_settlement.settlement_date not between v_rec.period_start and v_rec.period_end then
    raise exception 'Journalised settlement must match this account, currency and reconciliation period';
  end if;
  select * into v_payment from sales.customer_payments
    where customer_payment_id=v_settlement.customer_payment_id;
  select * into v_journal from finance.journal_entries
    where journal_id=v_settlement.journal_id and journal_status='POSTED';
  if not found then raise exception 'Settlement journal must be posted before bank reconciliation'; end if;
  if not exists(select 1 from finance.journal_lines jl
    where jl.journal_id=v_journal.journal_id and jl.account_id=v_account.gl_account_id
      and jl.original_currency_code=v_settlement.currency_code
      and jl.original_debit_amount=v_settlement.settlement_amount) then
    raise exception 'Posted settlement journal does not debit the designated bank/cash control account for the settlement amount';
  end if;
  if p_matched_amount>v_settlement.settlement_amount or p_matched_amount>v_txn.amount then
    raise exception 'Match amount exceeds settlement or statement transaction amount';
  end if;
  select coalesce(sum(matched_amount),0) into v_used_settlement
    from finance.customer_receipt_reconciliation_matches
    where customer_receipt_settlement_id=p_customer_receipt_settlement_id and match_status='MATCHED';
  select coalesce(sum(matched_amount),0) into v_used_transaction
    from finance.customer_receipt_reconciliation_matches
    where bank_transaction_id=p_bank_transaction_id and match_status='MATCHED';
  v_used_transaction:=v_used_transaction+coalesce((
    select sum(m.matched_amount) from finance.bank_reconciliation_matches m
    where m.bank_transaction_id=p_bank_transaction_id and m.match_status='MATCHED'),0);
  if v_used_settlement+p_matched_amount>v_settlement.settlement_amount then
    raise exception 'Cumulative matches cannot exceed this receipt settlement';
  end if;
  if v_used_transaction+p_matched_amount>v_txn.amount then
    raise exception 'Cumulative matches across customer and supplier subledgers cannot exceed the statement credit';
  end if;
  insert into finance.customer_receipt_reconciliation_matches(
    reconciliation_id,bank_transaction_id,customer_receipt_settlement_id,
    matched_amount,idempotency_key,matched_by
  ) values(p_reconciliation_id,p_bank_transaction_id,p_customer_receipt_settlement_id,
    p_matched_amount,p_idempotency_key,p_actor_id)
  returning customer_receipt_reconciliation_match_id into v_match_id;
  if v_used_settlement+p_matched_amount=v_settlement.settlement_amount then
    update finance.customer_receipt_settlements set settlement_status='SETTLED'
      where customer_receipt_settlement_id=p_customer_receipt_settlement_id;
  end if;
  insert into finance.bank_reconciliation_events(reconciliation_id,event_type,event_data,actor_id)
  values(p_reconciliation_id,'CUSTOMER_RECEIPT_SETTLEMENT_MATCHED',
    jsonb_build_object('match_id',v_match_id,'settlement_id',p_customer_receipt_settlement_id,
      'customer_payment_id',v_payment.customer_payment_id,'bank_transaction_id',p_bank_transaction_id,
      'matched_amount',p_matched_amount,'currency_code',v_settlement.currency_code),p_actor_id);
  return v_match_id;
end;
$$;

revoke all on function finance.match_customer_receipt_settlement_to_bank_transaction(uuid,uuid,uuid,numeric,uuid,uuid) from public,anon,authenticated;
grant execute on function finance.match_customer_receipt_settlement_to_bank_transaction(uuid,uuid,uuid,numeric,uuid,uuid) to service_role;
