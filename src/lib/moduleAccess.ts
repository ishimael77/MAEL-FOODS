export const modulePermissionPrefixes: Record<string, string[]> = {
  sales: ['sales.'],
  partnerships: ['partnerships.'],
  organisations: ['org.organisations.', 'org.contacts.', 'org.addresses.', 'org.verifications.', 'crm.customers.', 'procurement.suppliers.'],
  catalogue: ['catalog.products.', 'catalog.categories.'],
  'supplier-pricing': ['catalog.supplier_products.', 'catalog.supplier_prices.'],
  procurement: ['procurement.'],
  inventory: ['inventory.', 'procurement.receipts.', 'procurement.quality.'],
  logistics: ['logistics.'],
  finance: ['finance.'],
  people: ['identity.', 'hr.'],
  governance: ['governance.', 'risk.'],
  audit: ['audit.'],
  reports: ['sales.', 'inventory.', 'finance.', 'logistics.', 'governance.', 'risk.', 'audit.records.'],
  documents: ['documents.files.', 'documents.records.'],
  settings: ['system.settings.', 'platform.settings.'],
};

export function canAccessModule(moduleId: string, permissions: readonly string[]): boolean {
  if (moduleId === 'dashboard') return true;
  const prefixes = modulePermissionPrefixes[moduleId] ?? [];
  return permissions.some(permission => prefixes.some(prefix => permission.startsWith(prefix)));
}
