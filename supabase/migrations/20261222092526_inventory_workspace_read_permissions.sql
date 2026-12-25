-- Grant inventory visibility to operational roles. Write permissions remain separate.
INSERT INTO identity.role_permissions(role_id,permission_id)
SELECT r.role_id,p.permission_id FROM identity.roles r CROSS JOIN identity.permissions p
WHERE r.role_code IN ('PLATFORM_ADMIN','OPERATIONS_MANAGER','WAREHOUSE_MANAGER','WAREHOUSE_OFFICER','LOGISTICS_MANAGER')
AND p.permission_code IN ('inventory.stock.read','inventory.movements.read')
ON CONFLICT DO NOTHING;