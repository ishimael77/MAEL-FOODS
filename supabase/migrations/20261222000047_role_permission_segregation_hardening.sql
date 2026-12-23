-- MAEL FOODS EMS
-- Migration 0047: least-privilege refinement of the initial role catalogue.
-- These are permission catalogue grants, not transaction approvals; DoA,
-- maker-checker and actor-separation validations remain mandatory.

BEGIN;

-- Board members receive oversight information and governance approvals, not
-- unrestricted access to every operational or personal-data record.
DELETE FROM identity.role_permissions rp
USING identity.roles r
WHERE rp.role_id=r.role_id AND r.role_code='BOARD_MEMBER';

INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON p.permission_code IN (
  'org.organisations.read',
  'finance.reports.read','finance.reports.export',
  'governance.policies.read',
  'governance.approvals.read','governance.approvals.approve',
  'governance.doa.read',
  'risk.register.read','risk.incidents.read',
  'audit.records.read','audit.records.export',
  'documents.records.read'
)
WHERE r.role_code='BOARD_MEMBER'
ON CONFLICT DO NOTHING;

-- Board approves policy/authority matters; management administers the policies.
DELETE FROM identity.role_permissions rp
USING identity.roles r, identity.permissions p
WHERE rp.role_id=r.role_id AND rp.permission_id=p.permission_id
  AND r.role_code='BOARD_MEMBER'
  AND p.permission_code='governance.policies.manage';

-- Executive export access is limited to approved financial reporting.
DELETE FROM identity.role_permissions rp
USING identity.roles r, identity.permissions p
WHERE rp.role_id=r.role_id AND rp.permission_id=p.permission_id
  AND r.role_code='MANAGING_DIRECTOR'
  AND p.action_code='export'
  AND p.permission_code <> 'finance.reports.export';

-- Procurement owns sourcing and commercial purchasing, not AP approval or payment execution.
DELETE FROM identity.role_permissions rp
USING identity.roles r, identity.permissions p
WHERE rp.role_id=r.role_id AND rp.permission_id=p.permission_id
  AND r.role_code IN ('PROCUREMENT_MANAGER','PROCUREMENT_OFFICER')
  AND p.domain_code='procurement'
  AND p.resource_code IN ('supplier_bills','supplier_payments');

-- Finance Manager reviews and approves supplier liabilities and customer allocations.
INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON p.permission_code IN (
  'procurement.supplier_bills.read','procurement.supplier_bills.create','procurement.supplier_bills.approve',
  'procurement.supplier_payments.read','procurement.supplier_payments.propose','procurement.supplier_payments.approve',
  'sales.invoices.read','sales.payments.read','sales.payments.allocate','sales.payments.reverse',
  'procurement.purchase_orders.read','procurement.receipts.read','inventory.stock.read'
)
WHERE r.role_code='FINANCE_MANAGER'
ON CONFLICT DO NOTHING;

-- Finance Officer prepares and executes approved payments and posts approved journals.
-- Approval rights remain with the Finance Manager or higher delegated authority.
INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON p.permission_code IN (
  'finance.journals.post',
  'procurement.supplier_bills.read','procurement.supplier_bills.create',
  'procurement.supplier_payments.read','procurement.supplier_payments.propose','procurement.supplier_payments.execute',
  'sales.invoices.read','sales.payments.read','sales.payments.record','sales.payments.allocate',
  'procurement.purchase_orders.read','procurement.receipts.read','inventory.stock.read'
)
WHERE r.role_code='FINANCE_OFFICER'
ON CONFLICT DO NOTHING;

-- Warehouse custody staff may request/report discrepancies but cannot approve
-- their own stock adjustments or write-offs.
DELETE FROM identity.role_permissions rp
USING identity.roles r, identity.permissions p
WHERE rp.role_id=r.role_id AND rp.permission_id=p.permission_id
  AND r.role_code='WAREHOUSE_MANAGER'
  AND p.permission_code='inventory.stock.adjust';

-- Operations Manager receives the delegated operational adjustment/write-off
-- permissions; actual posting still requires approval and audit evidence.
INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON p.permission_code IN (
  'inventory.stock.adjust','inventory.stock.writeoff',
  'inventory.movements.read','inventory.movements.post','inventory.movements.reverse'
)
WHERE r.role_code='OPERATIONS_MANAGER'
ON CONFLICT DO NOTHING;

-- Sales staff create and manage orders; Finance owns invoice posting and receipts.
DELETE FROM identity.role_permissions rp
USING identity.roles r, identity.permissions p
WHERE rp.role_id=r.role_id AND rp.permission_id=p.permission_id
  AND r.role_code IN ('SALES_MANAGER','SALES_OFFICER')
  AND p.permission_code='sales.invoices.create';

-- Customer service and logistics officers cannot impersonate customer delivery
-- acceptance. They may capture evidence; confirmation is separately controlled.
DELETE FROM identity.role_permissions rp
USING identity.roles r, identity.permissions p
WHERE rp.role_id=r.role_id AND rp.permission_id=p.permission_id
  AND r.role_code IN ('CUSTOMER_SERVICE_OFFICER','LOGISTICS_OFFICER')
  AND p.permission_code='logistics.deliveries.confirm';

COMMIT;
