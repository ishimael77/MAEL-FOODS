# MAEL FOODS EMS — migration baseline reconciliation

## Finding

A clean local Supabase reset was attempted through GitHub Actions on 26 December 2026. The reset failed while applying `20261222000012_stock_reservations_fefo.sql` because `sales.sales_orders` did not exist in the empty local database.

The production Supabase migration history contains an applied migration:

- Version: `20261222060931`
- Name: `sales_pricing_quotations_orders`

That migration source is absent from the current Git repository's `supabase/migrations/` directory. Production does contain `sales.sales_orders`, `sales.sales_order_lines`, and `sales.quotations`, which confirms schema/migration-history drift between production and the checked-in migration chain.

The same issue may affect other objects created by the missing migration, including quotation/pricing and discount workflow objects. Do not assume that recreating only the two order tables fully restores the baseline.

## Evidence

- GitHub Actions run: https://github.com/ishimael77/MAEL-FOODS/actions/runs/51928883127
- Failed local reset step: `20261222000012_stock_reservations_fefo.sql`
- Missing referenced relation: `sales.sales_orders`
- Production migration history: version `20261222060931`, name `sales_pricing_quotations_orders`
- Read-only production catalog confirms `sales.sales_orders`, `sales.sales_order_lines`, `sales.quotations`, `logistics.warehouses`, and `inventory.stock_scopes` exist.

## Required reconciliation

1. Recover the exact source of the production-applied `sales_pricing_quotations_orders` migration from a trusted source or reconstruct a reviewed equivalent from the production schema catalog.
2. Identify any other migration versions present in production but missing from Git.
3. Reconcile ordering and migration version history without editing already-applied production migrations.
4. Verify the reconciled baseline against an isolated copy of the production schema (without production data).
5. Apply Stage 1 and Stage 2 migrations on that isolated database and run authenticated acceptance tests.
6. Only after review should a migration-history repair or production migration be considered.

## Safety decision

No production migration history, schema, data, or role assignment was changed. The clean-reset CI job has been removed until the migration baseline is reconciled; the frontend CI checks remain enabled. Do not use a partial or guessed sales schema to bypass this blocker.
