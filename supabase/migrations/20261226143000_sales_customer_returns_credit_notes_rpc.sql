begin;
insert into identity.permissions(permission_code,permission_name,domain_code,resource_code,action_code,permission_description,is_sensitive)
values
('sales.returns.create','Create customer returns','SALES','RETURNS','CREATE','Register customer returns against issued invoices.',false),
('sales.returns.read','View customer returns','SALES','RETURNS','READ','View customer return cases and inspection status.',false),
('sales.returns.receive','Receive customer returns','SALES','RETURNS','RECEIVE','Record physical receipt and evidence for customer returns.',true),
('sales.returns.inspect','Inspect customer returns','SALES','RETURNS','INSPECT','Record accepted and rejected quantities and inventory disposition.',true),
('sales.credit_notes.create','Prepare customer credit notes','SALES','CREDIT_NOTES','CREATE','Prepare credit notes from inspected accepted returns.',true),
('sales.credit_notes.issue','Issue customer credit notes','SALES','CREDIT_NOTES','ISSUE','Independently issue prepared credit notes.',true)
on conflict(permission_code) do update set permission_name=excluded.permission_name,permission_description=excluded.permission_description,is_active=true,is_sensitive=excluded.is_sensitive;

create or replace function public.list_customer_return_invoice_lines(p_customer_invoice_id uuid)
returns table(customer_invoice_line_id uuid,line_number integer,description_snapshot text,invoiced_quantity numeric,previously_returned_quantity numeric,returnable_quantity numeric,unit_id uuid,unit_price numeric,currency_code varchar)
language plpgsql stable security definer set search_path=''
as $function$
begin
 if auth.uid() is null then raise exception 'Authentication is required' using errcode='42501'; end if;
 if not public.has_permission('sales.invoices.read',null) or not public.has_permission('sales.returns.create',null) then raise exception 'You do not have permission to prepare customer returns' using errcode='42501'; end if;
 if not exists(select 1 from sales.customer_invoices i where i.customer_invoice_id=p_customer_invoice_id and i.invoice_status='ISSUED' and i.voided_at is null) then raise exception 'Returns require an issued, non-voided customer invoice'; end if;
 return query
 select il.customer_invoice_line_id,il.line_number,il.description_snapshot,il.invoiced_quantity,
 coalesce(sum(case when cr.customer_return_id is not null then case when rl.inspected_at is null then rl.requested_quantity else rl.accepted_quantity end else 0 end),0)::numeric,
 greatest(il.invoiced_quantity-coalesce(sum(case when cr.customer_return_id is not null then case when rl.inspected_at is null then rl.requested_quantity else rl.accepted_quantity end else 0 end),0),0)::numeric,
 il.unit_id,il.unit_price,i.currency_code
 from sales.customer_invoice_lines il join sales.customer_invoices i on i.customer_invoice_id=il.customer_invoice_id
 left join sales.customer_return_lines rl on rl.customer_invoice_line_id=il.customer_invoice_line_id
 left join sales.customer_returns cr on cr.customer_return_id=rl.customer_return_id and cr.return_status<>'CANCELLED'
 where il.customer_invoice_id=p_customer_invoice_id
 group by il.customer_invoice_line_id,il.line_number,il.description_snapshot,il.invoiced_quantity,il.unit_id,il.unit_price,i.currency_code
 having il.invoiced_quantity>coalesce(sum(case when cr.customer_return_id is not null then case when rl.inspected_at is null then rl.requested_quantity else rl.accepted_quantity end else 0 end),0)
 order by il.line_number;
end;$function$;

create or replace function public.create_customer_return(p_return_number varchar,p_customer_invoice_id uuid,p_return_date date,p_return_reason text,p_lines jsonb,p_idempotency_key uuid)
returns uuid language plpgsql security definer set search_path=''
as $function$
begin
 if auth.uid() is null then raise exception 'Authentication is required' using errcode='42501'; end if;
 if not public.has_permission('sales.returns.create',null) then raise exception 'You do not have permission to create customer returns' using errcode='42501'; end if;
 return sales.create_customer_return(p_return_number,p_customer_invoice_id,p_return_date,p_return_reason,p_lines,p_idempotency_key,auth.uid());
end;$function$;

create or replace function public.receive_customer_return(p_customer_return_id uuid,p_evidence_reference text)
returns void language plpgsql security definer set search_path=''
as $function$
begin
 if auth.uid() is null then raise exception 'Authentication is required' using errcode='42501'; end if;
 if not public.has_permission('sales.returns.receive',null) then raise exception 'You do not have permission to receive customer returns' using errcode='42501'; end if;
 perform sales.receive_customer_return(p_customer_return_id,auth.uid(),p_evidence_reference);
end;$function$;

create or replace function public.inspect_customer_return_line(p_customer_return_line_id uuid,p_accepted_quantity numeric,p_rejected_quantity numeric,p_inventory_disposition varchar,p_inspection_notes text)
returns void language plpgsql security definer set search_path=''
as $function$
begin
 if auth.uid() is null then raise exception 'Authentication is required' using errcode='42501'; end if;
 if not public.has_permission('sales.returns.inspect',null) then raise exception 'You do not have permission to inspect customer returns' using errcode='42501'; end if;
 perform sales.inspect_customer_return_line(p_customer_return_line_id,p_accepted_quantity,p_rejected_quantity,p_inventory_disposition,p_inspection_notes,auth.uid());
end;$function$;

create or replace function public.create_customer_credit_note_from_return(p_customer_return_id uuid,p_credit_note_number varchar,p_credit_note_date date)
returns uuid language plpgsql security definer set search_path=''
as $function$
begin
 if auth.uid() is null then raise exception 'Authentication is required' using errcode='42501'; end if;
 if not public.has_permission('sales.credit_notes.create',null) then raise exception 'You do not have permission to prepare customer credit notes' using errcode='42501'; end if;
 return sales.create_customer_credit_note_from_return(p_customer_return_id,p_credit_note_number,p_credit_note_date,auth.uid());
end;$function$;

create or replace function public.issue_customer_credit_note(p_customer_credit_note_id uuid)
returns void language plpgsql security definer set search_path=''
as $function$
begin
 if auth.uid() is null then raise exception 'Authentication is required' using errcode='42501'; end if;
 if not public.has_permission('sales.credit_notes.issue',null) then raise exception 'You do not have permission to issue customer credit notes' using errcode='42501'; end if;
 perform sales.issue_customer_credit_note(p_customer_credit_note_id,auth.uid());
end;$function$;

revoke all on function public.list_customer_return_invoice_lines(uuid) from public,anon;
revoke all on function public.create_customer_return(varchar,uuid,date,text,jsonb,uuid) from public,anon;
revoke all on function public.receive_customer_return(uuid,text) from public,anon;
revoke all on function public.inspect_customer_return_line(uuid,numeric,numeric,varchar,text) from public,anon;
revoke all on function public.create_customer_credit_note_from_return(uuid,varchar,date) from public,anon;
revoke all on function public.issue_customer_credit_note(uuid) from public,anon;
grant execute on function public.list_customer_return_invoice_lines(uuid) to authenticated;
grant execute on function public.create_customer_return(varchar,uuid,date,text,jsonb,uuid) to authenticated;
grant execute on function public.receive_customer_return(uuid,text) to authenticated;
grant execute on function public.inspect_customer_return_line(uuid,numeric,numeric,varchar,text) to authenticated;
grant execute on function public.create_customer_credit_note_from_return(uuid,varchar,date) to authenticated;
grant execute on function public.issue_customer_credit_note(uuid) to authenticated;

create or replace function public.list_customer_returns_workspace()
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_result jsonb;
begin
 if auth.uid() is null then raise exception 'Authentication is required' using errcode='42501'; end if;
 if not public.has_permission('sales.returns.read',null) then raise exception 'You do not have permission to view customer returns' using errcode='42501'; end if;
 select jsonb_build_object(
  'returns',coalesce((
   select jsonb_agg(jsonb_build_object(
    'customer_return_id',r.customer_return_id,'return_number',r.return_number,
    'customer_invoice_id',r.customer_invoice_id,'invoice_number',i.invoice_number,
    'customer_name',coalesce(o.trading_name,o.legal_name),
    'return_date',r.return_date,'return_reason',r.return_reason,'return_status',r.return_status,
    'created_at',r.created_at,'received_at',r.received_at,
    'lines',coalesce((select jsonb_agg(jsonb_build_object(
      'customer_return_line_id',rl.customer_return_line_id,
      'customer_invoice_line_id',rl.customer_invoice_line_id,
      'line_number',rl.line_number,'description_snapshot',il.description_snapshot,
      'requested_quantity',rl.requested_quantity,'accepted_quantity',rl.accepted_quantity,
      'rejected_quantity',rl.rejected_quantity,'inventory_disposition',rl.inventory_disposition,
      'inspection_notes',rl.inspection_notes,'inspected_at',rl.inspected_at
    ) order by rl.line_number) from sales.customer_return_lines rl
      join sales.customer_invoice_lines il on il.customer_invoice_line_id=rl.customer_invoice_line_id
      where rl.customer_return_id=r.customer_return_id),'[]'::jsonb)
   ) order by r.created_at desc)
   from sales.customer_returns r
   join sales.customer_invoices i on i.customer_invoice_id=r.customer_invoice_id
   join org.organisations o on o.organisation_id=i.organisation_id
  ),'[]'::jsonb),
  'credit_notes',coalesce((
   select jsonb_agg(jsonb_build_object(
    'customer_credit_note_id',cn.customer_credit_note_id,
    'credit_note_number',cn.credit_note_number,'customer_return_id',cn.customer_return_id,
    'return_number',r.return_number,'customer_invoice_id',cn.customer_invoice_id,
    'invoice_number',i.invoice_number,'customer_name',coalesce(o.trading_name,o.legal_name),
    'currency_code',cn.currency_code,'credit_note_date',cn.credit_note_date,
    'grand_total',cn.grand_total,'credit_note_status',cn.credit_note_status,
    'created_by',cn.created_by,'issued_by',cn.issued_by,'created_at',cn.created_at
   ) order by cn.created_at desc)
   from sales.customer_credit_notes cn
   join sales.customer_returns r on r.customer_return_id=cn.customer_return_id
   join sales.customer_invoices i on i.customer_invoice_id=cn.customer_invoice_id
   join org.organisations o on o.organisation_id=cn.organisation_id
  ),'[]'::jsonb)
 ) into v_result;
 return v_result;
end;$function$;
revoke all on function public.list_customer_returns_workspace() from public,anon;
grant execute on function public.list_customer_returns_workspace() to authenticated;
comment on function public.list_customer_returns_workspace() is 'Permission-scoped customer returns and credit note workspace; requires sales.returns.read.';

commit;