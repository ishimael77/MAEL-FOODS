import assert from 'node:assert/strict';
import test from 'node:test';
import { canAccessModule } from './moduleAccess';

test('Warehouse Officer receives warehouse and dispatch workspaces only', () => {
  const permissions = [
    'inventory.stock.read',
    'inventory.movements.read',
    'inventory.stock.reserve',
    'inventory.stock.transfer',
    'logistics.dispatches.create',
    'logistics.dispatches.read',
    'procurement.receipts.read',
    'procurement.receipts.record',
  ];
  assert.equal(canAccessModule('inventory', permissions), true);
  assert.equal(canAccessModule('logistics', permissions), true);
  assert.equal(canAccessModule('reports', permissions), true);
  assert.equal(canAccessModule('finance', permissions), false);
  assert.equal(canAccessModule('people', permissions), false);
  assert.equal(canAccessModule('governance', permissions), false);
  assert.equal(canAccessModule('documents', permissions), false);
  assert.equal(canAccessModule('settings', permissions), false);
});

test('Finance Officer cannot open HR, governance or system settings', () => {
  const permissions = [
    'finance.journals.create',
    'finance.journals.post',
    'finance.journals.read',
    'finance.reconciliation.create',
    'finance.reconciliation.read',
    'finance.reconciliation.submit',
    'finance.reports.read',
    'procurement.supplier_bills.read',
    'sales.payments.read',
  ];
  assert.equal(canAccessModule('finance', permissions), true);
  assert.equal(canAccessModule('people', permissions), false);
  assert.equal(canAccessModule('governance', permissions), false);
  assert.equal(canAccessModule('settings', permissions), false);
});

test('HR Manager can access employee administration but not finance or inventory', () => {
  const permissions = [
    'hr.employees.create',
    'hr.employees.read',
    'hr.employees.update',
    'identity.roles.read',
    'identity.users.invite',
    'identity.users.read',
  ];
  assert.equal(canAccessModule('people', permissions), true);
  assert.equal(canAccessModule('finance', permissions), false);
  assert.equal(canAccessModule('inventory', permissions), false);
  assert.equal(canAccessModule('settings', permissions), false);
});

test('Board Member and Internal Auditor receive only modules supported by their assigned permissions', () => {
  const board = [
    'audit.records.export', 'audit.records.read', 'documents.records.read',
    'finance.reports.export', 'finance.reports.read', 'governance.approvals.approve',
    'governance.approvals.decide', 'governance.approvals.read', 'governance.doa.read',
    'governance.policies.approve', 'governance.policies.read', 'governance.risks.read',
    'org.organisations.read', 'risk.incidents.read', 'risk.register.read',
  ];
  assert.equal(canAccessModule('finance', board), true);
  assert.equal(canAccessModule('governance', board), true);
  assert.equal(canAccessModule('documents', board), true);
  assert.equal(canAccessModule('people', board), false);
  assert.equal(canAccessModule('inventory', board), false);

  const auditor = [
    'audit.records.read', 'documents.records.read', 'finance.journals.read',
    'finance.reconciliation.read', 'finance.reports.read', 'governance.approvals.read',
    'governance.doa.read', 'governance.policies.read', 'governance.risks.read',
    'hr.employees.read', 'identity.roles.read', 'identity.users.read',
    'inventory.movements.read', 'inventory.stock.read', 'logistics.deliveries.read',
  ];
  for (const moduleId of ['finance', 'governance', 'people', 'inventory', 'logistics', 'documents']) {
    assert.equal(canAccessModule(moduleId, auditor), true, moduleId);
  }
});

test('Internal Audit access is separate and follows audit-specific permissions', () => {
  const auditor = ['audit.records.read','audit.records.perform','audit.records.export','audit.findings.verify'];
  assert.equal(canAccessModule('audit', auditor), true);
  assert.equal(canAccessModule('governance', auditor), false);
  assert.equal(canAccessModule('finance', auditor), false);

  const board = ['audit.records.read','audit.findings.accept_risk'];
  assert.equal(canAccessModule('audit', board), true);
  assert.equal(canAccessModule('governance', board), false);

  const actionOwner = ['audit.findings.respond'];
  assert.equal(canAccessModule('audit', actionOwner), true);
  assert.equal(canAccessModule('governance', actionOwner), false);
  assert.equal(canAccessModule('audit', []), false);
});

test('No permission grants access to sensitive modules; dashboard is the only universal module', () => {
  for (const moduleId of ['sales','organisations','catalogue','supplier-pricing','procurement','inventory','logistics','finance','people','governance','audit','reports','documents','settings']) {
    assert.equal(canAccessModule(moduleId, []), false, moduleId);
  }
  assert.equal(canAccessModule('dashboard', []), true);
});

test('Department approvers can open the assigned-approval Governance workspace without broad policy or finance access', () => {
  const permissions = ['governance.approvals.decide'];
  assert.equal(canAccessModule('governance', permissions), true);
  assert.equal(canAccessModule('finance', permissions), false);
  assert.equal(canAccessModule('procurement', permissions), false);
  assert.equal(canAccessModule('people', permissions), false);
});
