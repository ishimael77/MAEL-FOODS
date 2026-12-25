-- MAEL FOODS Migration 0020: General Ledger Journal Immutability Hardening
create or replace function finance.guard_journal_line_changes()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_old_journal_id uuid; v_new_journal_id uuid;
begin
 if tg_op<>'INSERT' then
  v_old_journal_id:=old.journal_id;
  perform 1 from finance.journal_entries j where j.journal_id=v_old_journal_id and j.journal_status='DRAFT' for update;
  if not found then raise exception 'Lines cannot be removed or changed after their journal leaves DRAFT status'; end if;
 end if;
 if tg_op<>'DELETE' then
  v_new_journal_id:=new.journal_id;
  perform 1 from finance.journal_entries j where j.journal_id=v_new_journal_id and j.journal_status='DRAFT' for update;
  if not found then raise exception 'Lines can only be added to or moved into a DRAFT journal'; end if;
 end if;
 if tg_op='DELETE' then return old; else return new; end if;
end $$;
revoke all on function finance.guard_journal_line_changes() from public,anon,authenticated;
