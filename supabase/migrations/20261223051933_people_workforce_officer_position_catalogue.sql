
do $seed$
declare d_board uuid; d_exec uuid; d_fin uuid; d_sales uuid; d_proc uuid; d_ops uuid; d_log uuid; d_hr uuid; d_audit uuid;
declare p_board uuid; p_md uuid; p_finm uuid; p_salesm uuid; p_procm uuid; p_opsm uuid; p_logm uuid; p_hrm uuid;
begin
 select department_id into d_board from hr.departments where department_code='BOARD_GOV';
 select department_id into d_exec from hr.departments where department_code='EXEC_OFFICE';
 select department_id into d_fin from hr.departments where department_code='FINANCE';
 select department_id into d_sales from hr.departments where department_code='SALES';
 select department_id into d_proc from hr.departments where department_code='PROCUREMENT';
 select department_id into d_ops from hr.departments where department_code='OPERATIONS';
 select department_id into d_log from hr.departments where department_code='LOGISTICS';
 select department_id into d_hr from hr.departments where department_code='PEOPLE';
 select department_id into d_audit from hr.departments where department_code='INTERNAL_AUDIT';
 update hr.departments set parent_department_id=d_board where department_id=d_exec;
 update hr.departments set parent_department_id=d_exec where department_id in (d_fin,d_sales,d_proc,d_ops,d_log,d_hr);
 update hr.departments set parent_department_id=d_board where department_id=d_audit;
 insert into hr.positions(position_code,position_title,department_id,reports_to_position_id,job_grade,position_description,is_managerial)
 values
 ('FINANCE_OFFICER','Finance Officer',d_fin,(select position_id from hr.positions where position_code='FINANCE_MANAGER'),'OFFICER','Finance processing and reconciliation duties.',false),
 ('SALES_OFFICER','Sales Officer',d_sales,(select position_id from hr.positions where position_code='SALES_MANAGER'),'OFFICER','Customer orders, quotations and sales coordination.',false),
 ('CUSTOMER_SERVICE_OFFICER','Customer Service Officer',d_sales,(select position_id from hr.positions where position_code='SALES_MANAGER'),'OFFICER','Customer enquiries and service support.',false),
 ('PROCUREMENT_OFFICER','Procurement Officer',d_proc,(select position_id from hr.positions where position_code='PROCUREMENT_MANAGER'),'OFFICER','Supplier sourcing and purchase processing.',false),
 ('WAREHOUSE_MANAGER','Warehouse Manager',d_ops,(select position_id from hr.positions where position_code='OPERATIONS_MANAGER'),'MANAGEMENT','Warehouse custody, receiving and stock operations.',true),
 ('WAREHOUSE_OFFICER','Warehouse Officer',d_ops,(select position_id from hr.positions where position_code='WAREHOUSE_MANAGER'),'OFFICER','Goods receiving, put-away and picking duties.',false),
 ('QUALITY_INSPECTOR','Quality Inspector',d_ops,null,'SPECIALIST','Independent inspection and quality disposition recommendation.',false),
 ('LOGISTICS_OFFICER','Logistics Officer',d_log,(select position_id from hr.positions where position_code='LOGISTICS_MANAGER'),'OFFICER','Dispatch and delivery coordination.',false)
 on conflict(position_code) do update set position_title=excluded.position_title,department_id=excluded.department_id,reports_to_position_id=excluded.reports_to_position_id,job_grade=excluded.job_grade,position_description=excluded.position_description,is_managerial=excluded.is_managerial;
end;
$seed$;
