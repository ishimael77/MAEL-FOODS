-- MAEL FOODS | Migration 0040
-- Finalise customer refunds only after the linked payout journal is posted.

create or replace function finance.finalize_customer_refund_payout()
returns trigger
language plpgsql security definer set search_path=''
as $$
declare v_refund finance.customer_refunds%rowtype;
begin
  if new.journal_status='POSTED' and old.journal_status is distinct from new.journal_status
     and new.reversal_of_journal_id is null then
    select * into v_refund from finance.customer_refunds
      where disbursement_journal_id=new.journal_id for update;
    if found and v_refund.refund_status='PAYOUT_DRAFTED' then
      update finance.customer_refunds
        set refund_status='PAID'
        where customer_refund_id=v_refund.customer_refund_id;
      insert into finance.customer_refund_events(
        customer_refund_id,event_type,event_data,actor_id
      ) values(v_refund.customer_refund_id,'REFUND_PAID',
        jsonb_build_object('disbursement_journal_id',new.journal_id,
          'journal_number',new.journal_number,'posted_at',new.posted_at),new.posted_by);
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_finalize_customer_refund_payout on finance.journal_entries;
create trigger trg_finalize_customer_refund_payout
after update of journal_status on finance.journal_entries
for each row execute function finance.finalize_customer_refund_payout();

revoke all on function finance.finalize_customer_refund_payout() from public,anon,authenticated;
