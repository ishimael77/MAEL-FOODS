begin;
create or replace function public.create_tax_configuration_request(
 p_tax_code_id uuid,p_tax_code varchar,p_tax_name varchar,p_country_id uuid,p_tax_category varchar,
 p_calculation_method varchar,p_description text,p_rate_value numeric,p_rate_basis varchar,
 p_effective_from date,p_effective_to date,p_legal_reference varchar,p_approval_reference varchar
)
returns uuid language plpgsql security definer set search_path=''
as $f$
declare v_user uuid:=auth.uid();v_type varchar(24);v_id uuid:=gen_random_uuid();v_number varchar(40);
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not public.has_permission('system.settings.tax.propose',null) then raise exception 'Tax configuration proposal permission required' using errcode='42501'; end if;
 if p_rate_value is null or p_rate_value<0 or upper(p_rate_basis) not in ('PERCENT','DECIMAL')
  or (upper(p_rate_basis)='PERCENT' and p_rate_value>100) or (upper(p_rate_basis)='DECIMAL' and p_rate_value>1) then
  raise exception 'Tax rate value is invalid for its rate basis';
 end if;
 if p_effective_from is null or (p_effective_to is not null and p_effective_to<p_effective_from) then raise exception 'Valid effective dates are required'; end if;
 if length(btrim(coalesce(p_legal_reference,'')))<3 or length(btrim(coalesce(p_approval_reference,'')))<3 then raise exception 'Verified legal reference and internal approval reference are required'; end if;
 if p_tax_code_id is null then
  if nullif(btrim(p_tax_code),'') is null or upper(btrim(p_tax_code)) !~ '^[A-Z0-9_-]+$' or nullif(btrim(p_tax_name),'') is null
   or p_country_id is null or nullif(btrim(p_tax_category),'') is null or p_calculation_method is null
   or p_calculation_method not in ('INCLUSIVE','EXCLUSIVE','NONE') then
   raise exception 'New tax code requires code, name, country, category and a valid calculation method';
  end if;
  if not exists(select 1 from core.countries where country_id=p_country_id and is_active) then raise exception 'An active country is required'; end if;
  if exists(select 1 from core.tax_codes where tax_code=upper(btrim(p_tax_code))) then raise exception 'Tax code already exists'; end if;
  v_type:='CREATE_CODE_RATE';
 else
  if not exists(select 1 from core.tax_codes where tax_code_id=p_tax_code_id) then raise exception 'Selected tax code does not exist'; end if;
  v_type:='ADD_RATE';
 end if;
 v_number:='TAXREQ-'||to_char(clock_timestamp(),'YYYYMMDD')||'-'||upper(substr(replace(v_id::text,'-',''),1,8));
 insert into core.tax_configuration_requests(tax_configuration_request_id,request_number,request_type,tax_code_id,proposed_tax_code,proposed_tax_name,country_id,tax_category,calculation_method,description,rate_value,rate_basis,effective_from,effective_to,legal_reference,approval_reference,requested_by)
 values(v_id,v_number,v_type,p_tax_code_id,case when v_type='CREATE_CODE_RATE' then upper(btrim(p_tax_code)) end,case when v_type='CREATE_CODE_RATE' then btrim(p_tax_name) end,case when v_type='CREATE_CODE_RATE' then p_country_id end,case when v_type='CREATE_CODE_RATE' then btrim(p_tax_category) end,case when v_type='CREATE_CODE_RATE' then p_calculation_method end,nullif(btrim(p_description),''),p_rate_value,upper(btrim(p_rate_basis)),p_effective_from,p_effective_to,btrim(p_legal_reference),btrim(p_approval_reference),v_user);
 return v_id;
end;$f$;
revoke all on function public.create_tax_configuration_request(uuid,varchar,varchar,uuid,varchar,varchar,text,numeric,varchar,date,date,varchar,varchar) from public,anon;
grant execute on function public.create_tax_configuration_request(uuid,varchar,varchar,uuid,varchar,varchar,text,numeric,varchar,date,date,varchar,varchar) to authenticated;
commit;