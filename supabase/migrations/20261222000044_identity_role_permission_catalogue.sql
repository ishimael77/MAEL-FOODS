-- MAEL FOODS EMS
-- Migration 0044: Initial role and permission catalogue.
-- No user roles are assigned by this migration. Account provisioning and
-- role assignment remain controlled administrative operations.

BEGIN;

INSERT INTO identity.roles
  (role_code, role_name, role_description, scope_type, is_system_role, is_active)
VALUES
  ('PLATFORM_ADMIN','Platform Administrator','Manages platform configuration and controlled identity provisioning; does not receive business transaction approval authority.','SYSTEM',TRUE,TRUE),
  ('BOARD_MEMBER','Board Member','Provides Board-level oversight and exercises reserved governance authority.','ORGANISATION',FALSE,TRUE),
  ('MANAGING_DIRECTOR','Managing Director','Leads daily executive operations and approves matters within delegated authority.','ORGANISATION',FALSE,TRUE),
  ('INTERNAL_AUDITOR','Internal Auditor','Performs independent assurance and audit activities; cannot approve operational transactions.','ORGANISATION',FALSE,TRUE),
  ('FINANCE_MANAGER','Finance Manager','Manages finance operations, financial controls and accounting review.','ORGANISATION',FALSE,TRUE),
  ('FINANCE_OFFICER','Finance Officer','Processes authorised finance transactions without self-approval authority.','ORGANISATION',FALSE,TRUE),
  ('PROCUREMENT_MANAGER','Procurement Manager','Manages supplier sourcing, procurement and commercial purchase controls.','ORGANISATION',FALSE,TRUE),
  ('PROCUREMENT_OFFICER','Procurement Officer','Processes supplier sourcing and purchase documentation.','ORGANISATION',FALSE,TRUE),
  ('WAREHOUSE_MANAGER','Warehouse Manager','Controls warehouse custody, inventory operations and dispatch supervision.','ORGANISATION',FALSE,TRUE),
  ('WAREHOUSE_OFFICER','Warehouse Officer','Performs receiving, storage, picking and dispatch activities.','ORGANISATION',FALSE,TRUE),
  ('OPERATIONS_MANAGER','Operations Manager','Oversees cross-functional operations and authorised operational exceptions.','ORGANISATION',FALSE,TRUE),
  ('QUALITY_INSPECTOR','Quality Inspector','Inspects products and records independent quality recommendations.','ORGANISATION',FALSE,TRUE),
  ('SALES_MANAGER','Sales Manager','Manages customer relationships, pricing governance and sales operations.','ORGANISATION',FALSE,TRUE),
  ('SALES_OFFICER','Sales Officer','Processes customer records, quotations and sales orders.','ORGANISATION',FALSE,TRUE),
  ('LOGISTICS_MANAGER','Logistics Manager','Manages transport, dispatch coordination and delivery performance.','ORGANISATION',FALSE,TRUE),
  ('LOGISTICS_OFFICER','Logistics Officer','Processes transport assignments and delivery records.','ORGANISATION',FALSE,TRUE),
  ('HR_MANAGER','HR Manager','Manages employee records and authorised human-resource operations.','ORGANISATION',FALSE,TRUE),
  ('CUSTOMER_SERVICE_OFFICER','Customer Service Officer','Handles customer enquiries, delivery issues and service cases.','ORGANISATION',FALSE,TRUE)
ON CONFLICT (role_code) DO UPDATE SET
  role_name = EXCLUDED.role_name,
  role_description = EXCLUDED.role_description,
  scope_type = EXCLUDED.scope_type,
  is_system_role = EXCLUDED.is_system_role,
  is_active = EXCLUDED.is_active,
  updated_at = NOW();

WITH permission_seed(domain_code,resource_code,action_code,permission_name,permission_description,is_sensitive) AS (
  VALUES
  ('identity','users','read','View user accounts','View internal identity records.',TRUE),
  ('identity','users','invite','Invite a user','Initiate controlled internal account provisioning.',TRUE),
  ('identity','users','suspend','Suspend a user','Suspend or deactivate access through an audited process.',TRUE),
  ('identity','roles','read','View roles','View role and permission catalogues.',TRUE),
  ('identity','roles','assign','Assign roles','Assign a role through authorised, audited provisioning.',TRUE),
  ('identity','roles','revoke','Revoke roles','Revoke a role through an authorised, audited process.',TRUE),
  ('org','organisations','read','View organisations','View company and counterparty records.',FALSE),
  ('org','organisations','create','Create organisations','Create organisation master records.',FALSE),
  ('org','organisations','update','Update organisations','Update organisation master records.',FALSE),
  ('catalog','products','read','View products','View product catalogue and specifications.',FALSE),
  ('catalog','products','create','Create products','Create product master records.',FALSE),
  ('catalog','products','update','Update products','Update product master records.',FALSE),
  ('catalog','products','approve','Approve products','Approve controlled product activation.',TRUE),
  ('crm','customers','read','View customers','View customer relationship records.',FALSE),
  ('crm','customers','create','Create customers','Register customer records.',FALSE),
  ('crm','customers','update','Update customers','Update customer relationship records.',FALSE),
  ('crm','customers','verify','Verify customers','Approve customer verification status.',TRUE),
  ('sales','quotations','read','View quotations','View customer quotations.',FALSE),
  ('sales','quotations','create','Create quotations','Prepare customer quotations.',FALSE),
  ('sales','quotations','submit','Submit quotations','Submit quotations for approval.',FALSE),
  ('sales','quotations','approve','Approve quotations','Approve quotations within delegated authority.',TRUE),
  ('sales','orders','read','View orders','View customer sales orders.',FALSE),
  ('sales','orders','create','Create orders','Create customer sales orders.',FALSE),
  ('sales','orders','update','Update orders','Amend orders subject to controlled workflow.',TRUE),
  ('sales','orders','confirm','Confirm orders','Confirm customer orders for fulfilment.',TRUE),
  ('sales','orders','cancel','Cancel orders','Cancel orders through an authorised workflow.',TRUE),
  ('sales','pricing','read','View pricing','View approved selling prices.',FALSE),
  ('sales','pricing','update','Maintain pricing','Maintain price lists under approval controls.',TRUE),
  ('sales','pricing','override','Override pricing','Apply exceptional prices or discounts under delegated authority.',TRUE),
  ('sales','invoices','read','View invoices','View customer invoices.',FALSE),
  ('sales','invoices','create','Create invoices','Generate invoices from eligible accepted deliveries.',TRUE),
  ('sales','invoices','void','Void invoices','Void invoices through controlled financial reversal.',TRUE),
  ('sales','payments','read','View customer payments','View customer receipts and allocations.',TRUE),
  ('sales','payments','record','Record customer payments','Record customer payment evidence.',TRUE),
  ('sales','payments','allocate','Allocate customer payments','Allocate receipts against eligible invoices.',TRUE),
  ('sales','payments','reverse','Reverse customer allocations','Reverse payment allocations through an audited process.',TRUE),
  ('procurement','suppliers','read','View suppliers','View supplier master records.',FALSE),
  ('procurement','suppliers','create','Create suppliers','Register supplier records.',FALSE),
  ('procurement','suppliers','update','Update suppliers','Update supplier records.',TRUE),
  ('procurement','suppliers','approve','Approve suppliers','Approve supplier onboarding or reinstatement.',TRUE),
  ('procurement','requisitions','read','View requisitions','View purchase requisitions.',FALSE),
  ('procurement','requisitions','create','Create requisitions','Create purchase requisitions.',FALSE),
  ('procurement','requisitions','submit','Submit requisitions','Submit requisitions for review.',FALSE),
  ('procurement','requisitions','approve','Approve requisitions','Approve requisitions within delegated authority.',TRUE),
  ('procurement','purchase_orders','read','View purchase orders','View purchase orders and amendments.',FALSE),
  ('procurement','purchase_orders','create','Create purchase orders','Prepare purchase orders.',FALSE),
  ('procurement','purchase_orders','amend','Amend purchase orders','Prepare controlled purchase order amendments.',TRUE),
  ('procurement','purchase_orders','approve','Approve purchase orders','Approve purchase orders within delegated authority.',TRUE),
  ('procurement','receipts','read','View goods receipts','View goods received notes.',FALSE),
  ('procurement','receipts','record','Record goods receipts','Record actual delivered quantities and evidence.',TRUE),
  ('procurement','quality','read','View quality inspections','View inspection results and disposition records.',FALSE),
  ('procurement','quality','inspect','Inspect goods','Perform independent quality inspections.',TRUE),
  ('procurement','quality','recommend','Recommend quality disposition','Record acceptance, quarantine or rejection recommendations.',TRUE),
  ('procurement','quality','disposition','Authorise commercial disposition','Authorise final commercial disposition after inspection.',TRUE),
  ('procurement','supplier_bills','read','View supplier bills','View supplier invoices and liabilities.',TRUE),
  ('procurement','supplier_bills','create','Record supplier bills','Capture supplier invoices for matching.',TRUE),
  ('procurement','supplier_bills','approve','Approve supplier bills','Approve matched supplier bills.',TRUE),
  ('procurement','supplier_payments','read','View supplier payments','View supplier payment records.',TRUE),
  ('procurement','supplier_payments','propose','Propose supplier payments','Prepare supplier payment proposals.',TRUE),
  ('procurement','supplier_payments','approve','Approve supplier payments','Approve supplier payments within delegated authority.',TRUE),
  ('procurement','supplier_payments','execute','Execute supplier payments','Execute authorised supplier disbursements.',TRUE),
  ('inventory','stock','read','View inventory','View stock quantities, lots and locations.',FALSE),
  ('inventory','stock','reserve','Reserve inventory','Reserve eligible stock for confirmed customer orders.',TRUE),
  ('inventory','stock','transfer','Transfer inventory','Initiate or process controlled warehouse transfers.',TRUE),
  ('inventory','stock','adjust','Adjust inventory','Process approved inventory adjustments.',TRUE),
  ('inventory','stock','writeoff','Write off inventory','Process approved inventory write-offs.',TRUE),
  ('inventory','movements','read','View inventory movements','View immutable stock movement history.',FALSE),
  ('inventory','movements','post','Post inventory movements','Post authorised inventory movements.',TRUE),
  ('inventory','movements','reverse','Reverse inventory movements','Reverse eligible movements through controlled reversal.',TRUE),
  ('logistics','dispatches','read','View dispatches','View warehouse dispatch records.',FALSE),
  ('logistics','dispatches','create','Create dispatches','Prepare dispatch records.',FALSE),
  ('logistics','dispatches','post','Post dispatches','Post authorised warehouse dispatches.',TRUE),
  ('logistics','deliveries','read','View deliveries','View delivery records and exceptions.',FALSE),
  ('logistics','deliveries','confirm','Confirm deliveries','Record customer-confirmed delivery outcomes.',TRUE),
  ('finance','journals','read','View journals','View general ledger journals.',TRUE),
  ('finance','journals','create','Create journal drafts','Prepare controlled journal drafts.',TRUE),
  ('finance','journals','approve','Approve journals','Approve journals through maker-checker controls.',TRUE),
  ('finance','journals','post','Post journals','Post approved journals to the general ledger.',TRUE),
  ('finance','journals','reverse','Reverse journals','Create authorised journal reversals.',TRUE),
  ('finance','reconciliation','read','View reconciliations','View bank and cash reconciliations.',TRUE),
  ('finance','reconciliation','create','Create reconciliations','Prepare reconciliation records.',TRUE),
  ('finance','reconciliation','submit','Submit reconciliations','Submit reconciliations for independent approval.',TRUE),
  ('finance','reconciliation','approve','Approve reconciliations','Approve reconciliations under maker-checker controls.',TRUE),
  ('finance','reports','read','View finance reports','View approved financial reports.',TRUE),
  ('finance','reports','export','Export finance reports','Export controlled financial reports.',TRUE),
  ('hr','employees','read','View employees','View employee records.',TRUE),
  ('hr','employees','create','Create employees','Create employee master records.',TRUE),
  ('hr','employees','update','Update employees','Update employee records.',TRUE),
  ('governance','policies','read','View policies','View controlled corporate policies.',FALSE),
  ('governance','policies','manage','Manage policies','Prepare and administer controlled policy versions.',TRUE),
  ('governance','approvals','read','View approvals','View approval requests and decisions.',TRUE),
  ('governance','approvals','approve','Approve governance matters','Approve matters within formal delegated authority.',TRUE),
  ('governance','doa','read','View delegated authority','View Delegation of Authority configuration.',TRUE),
  ('governance','doa','manage','Manage delegated authority','Maintain approved, versioned authority configuration.',TRUE),
  ('risk','register','read','View risk register','View enterprise and departmental risks.',TRUE),
  ('risk','register','create','Create risks','Register identified risks.',TRUE),
  ('risk','register','update','Update risks','Update risk assessments and treatments.',TRUE),
  ('risk','incidents','read','View incidents','View operational and compliance incidents.',TRUE),
  ('risk','incidents','report','Report incidents','Submit incident reports.',TRUE),
  ('risk','incidents','manage','Manage incidents','Coordinate authorised incident response.',TRUE),
  ('audit','records','read','View audit records','View audit evidence and trails.',TRUE),
  ('audit','records','perform','Perform audit','Conduct independent audit procedures.',TRUE),
  ('audit','records','export','Export audit evidence','Export approved audit evidence.',TRUE),
  ('documents','records','read','View documents','View authorised business documents.',FALSE),
  ('documents','records','create','Create documents','Create controlled business documents.',FALSE),
  ('documents','records','approve','Approve documents','Approve controlled documents.',TRUE),
  ('platform','settings','read','View platform settings','View system configuration.',TRUE),
  ('platform','settings','manage','Manage platform settings','Change approved platform configuration.',TRUE),
  ('platform','integrations','read','View integrations','View connected integrations.',TRUE),
  ('platform','integrations','manage','Manage integrations','Configure integrations and credentials securely.',TRUE)
)
INSERT INTO identity.permissions
  (permission_code,permission_name,domain_code,resource_code,action_code,permission_description,is_sensitive)
SELECT domain_code||'.'||resource_code||'.'||action_code,
       permission_name,domain_code,resource_code,action_code,permission_description,is_sensitive
FROM permission_seed
ON CONFLICT (permission_code) DO UPDATE SET
  permission_name=EXCLUDED.permission_name,
  permission_description=EXCLUDED.permission_description,
  is_sensitive=EXCLUDED.is_sensitive,
  is_active=TRUE;

-- Platform administration is deliberately separated from business approvals.
INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON
  (p.domain_code='identity' OR p.domain_code='platform' OR p.permission_code='audit.records.read')
WHERE r.role_code='PLATFORM_ADMIN'
ON CONFLICT DO NOTHING;

-- Board oversight: read access, controlled reporting and governance approvals.
INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON
  p.action_code IN ('read','export')
  OR p.permission_code IN ('governance.policies.manage','governance.approvals.approve','governance.doa.read')
WHERE r.role_code='BOARD_MEMBER'
ON CONFLICT DO NOTHING;

-- Managing Director: enterprise visibility and approval rights; posting remains segregated.
INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON
  p.action_code IN ('read','approve','export')
  OR p.permission_code IN ('governance.policies.manage','governance.doa.read','risk.register.create','risk.register.update')
WHERE r.role_code='MANAGING_DIRECTOR'
ON CONFLICT DO NOTHING;

-- Internal Audit: independent read/export and audit execution only.
INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON p.action_code IN ('read','export')
  OR p.permission_code='audit.records.perform'
WHERE r.role_code='INTERNAL_AUDITOR'
ON CONFLICT DO NOTHING;

-- Department managers receive domain-scoped operational permissions.
INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON p.domain_code='finance'
  AND p.action_code IN ('read','create','approve','submit','export')
WHERE r.role_code='FINANCE_MANAGER'
ON CONFLICT DO NOTHING;

INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON p.domain_code='procurement'
  AND NOT (p.resource_code='supplier_payments' AND p.action_code='execute')
  AND p.action_code IN ('read','create','update','submit','approve','amend','disposition','export')
WHERE r.role_code='PROCUREMENT_MANAGER'
ON CONFLICT DO NOTHING;

INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON p.domain_code='inventory'
  AND p.action_code IN ('read','reserve','transfer','adjust')
WHERE r.role_code='WAREHOUSE_MANAGER'
ON CONFLICT DO NOTHING;

INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON
  (p.domain_code IN ('inventory','logistics') AND p.action_code IN ('read','create','update','approve','post','confirm','transfer','reserve'))
  OR p.permission_code IN ('procurement.receipts.read','procurement.quality.read')
WHERE r.role_code='OPERATIONS_MANAGER'
ON CONFLICT DO NOTHING;

INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON
  (p.domain_code='sales' AND p.action_code IN ('read','create','update','submit','approve','confirm','override'))
  OR (p.domain_code='crm' AND p.action_code IN ('read','create','update','verify'))
WHERE r.role_code='SALES_MANAGER'
ON CONFLICT DO NOTHING;

INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON p.domain_code='logistics'
  AND p.action_code IN ('read','create','post','confirm')
WHERE r.role_code='LOGISTICS_MANAGER'
ON CONFLICT DO NOTHING;

INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON p.domain_code='hr'
WHERE r.role_code='HR_MANAGER'
ON CONFLICT DO NOTHING;

-- Officers process transactions but do not approve them.
INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON p.domain_code='finance'
  AND p.action_code IN ('read','create','submit')
WHERE r.role_code='FINANCE_OFFICER'
ON CONFLICT DO NOTHING;

INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON p.domain_code='procurement'
  AND p.action_code IN ('read','create','update','submit','record','recommend','propose')
WHERE r.role_code='PROCUREMENT_OFFICER'
ON CONFLICT DO NOTHING;

INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON
  (p.domain_code='inventory' AND p.action_code IN ('read','reserve','transfer'))
  OR (p.domain_code='logistics' AND p.resource_code='dispatches' AND p.action_code IN ('read','create'))
  OR (p.domain_code='procurement' AND p.resource_code='receipts' AND p.action_code IN ('read','record'))
WHERE r.role_code='WAREHOUSE_OFFICER'
ON CONFLICT DO NOTHING;

INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON
  (p.domain_code='sales' AND p.action_code IN ('read','create','update','submit'))
  OR (p.domain_code='crm' AND p.action_code IN ('read','create','update'))
WHERE r.role_code='SALES_OFFICER'
ON CONFLICT DO NOTHING;

INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON
  p.permission_code IN ('procurement.quality.read','procurement.quality.inspect','procurement.quality.recommend','inventory.stock.read','logistics.deliveries.read')
WHERE r.role_code='QUALITY_INSPECTOR'
ON CONFLICT DO NOTHING;

INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON p.domain_code='logistics'
  AND p.action_code IN ('read','create','confirm')
WHERE r.role_code='LOGISTICS_OFFICER'
ON CONFLICT DO NOTHING;

INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id
FROM identity.roles r
JOIN identity.permissions p ON
  p.permission_code IN ('sales.orders.read','sales.quotations.read','logistics.deliveries.read','logistics.deliveries.confirm','crm.customers.read')
WHERE r.role_code='CUSTOMER_SERVICE_OFFICER'
ON CONFLICT DO NOTHING;

-- No user-role assignments are created here. The first internal account must
-- be invited and assigned by an authorised administrator after identity checks.

COMMIT;
