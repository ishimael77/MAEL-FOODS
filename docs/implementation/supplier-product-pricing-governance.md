# Supplier Product & Pricing Governance

**Status:** Database migration applied to the MAEL FOODS Supabase project on 2026-12-22.  
**Migration:** `supplier_product_and_price_governance`  
**Migration version:** `20261222085832`

## Scope

This capability extends the existing catalogue tables. It does not create a duplicate supplier or price master.

### Supplier product capability
- Links an approved supplier organisation and active supplier role to an active catalogue product and optional active variant.
- Captures supplier item code/name, minimum order quantity and unit, lead time, quality status and effective dates.
- New capability submissions begin in `PENDING`.
- Approval, conditional approval, rejection, suspension and reactivation require the review permission and a reason.
- The submitter cannot review their own capability.
- Supplier product events are recorded in an append-only, RLS-protected audit table.

### Supplier pricing and market observations
- Extends `catalog.product_price_history` with quantity breaks, tax-inclusion indicator, payment and delivery term snapshots, reviewer, review time and approval reason.
- Supplier costs require a supplier organisation and an active approved supplier-product capability.
- Market observations are recorded separately and cannot be attributed to a supplier.
- New price records begin in `PENDING`; only an independent reviewer can approve or reject them.
- Supplier costs are reference inputs to procurement. They do not automatically set customer selling prices or rewrite purchase orders already approved.
- Price review events are retained in an RLS-protected audit table.

## Permission codes

- `catalog.supplier_products.read`
- `catalog.supplier_products.manage`
- `catalog.supplier_products.review`
- `catalog.supplier_prices.read`
- `catalog.supplier_prices.submit`
- `catalog.supplier_prices.review`

Platform Admin receives the full set. Managing Director receives read/review access. Procurement Manager receives read/submit access.

## RPC interface

- `list_supplier_product_pricing()`
- `create_supplier_product_capability(...)`
- `review_supplier_product_capability(...)`
- `submit_catalog_price(...)`
- `review_catalog_price(...)`

The functions require an authenticated user, check the corresponding permission, use an empty function search path, and revoke anonymous execution. Client direct table access remains revoked; audit tables have RLS enabled and forced.

## Verification

- Confirmed migration version `20261222085832` in Supabase migration history.
- Confirmed both audit tables have RLS enabled.
- Confirmed the five RPCs are present, use `SECURITY DEFINER` with empty search path, deny `anon` execution, and permit authenticated invocation subject to internal permission checks.
- Supabase critical security issue query returned no critical findings.
- Authenticated browser end-to-end tests have not yet been run.

## Application integration (2026-12-22)

- Added the Supplier Products & Pricing workspace screen at `src/components/SupplierProductPricingModule.tsx`.
- Integrated the screen into the Commercial navigation in `src/App.tsx`.
- The screen reads through the controlled `list_supplier_product_pricing()` RPC and submits/reviews through the five permission-checked RPCs documented above.
- Supplier dropdowns are restricted to organisations with active organisation and supplier-role statuses. Product selection is restricted to active catalogue products.
- Added `public.list_active_currencies()` as a permission-controlled reference RPC; the screen now uses active database currency records rather than accepting arbitrary currency codes.
- The currency RPC uses SECURITY DEFINER with an empty search path, denies anonymous execution, and requires an authenticated user with supplier-price read or submit permission.
- GitHub Actions CI passed on commit `daf9f6b69f56c0b90bfeaca67e0bd9e5ed9d6d55` (run `51019211542`): locked dependency installation, TypeScript validation and production build all completed successfully. Authenticated UI end-to-end testing is still outstanding.
- Reconstructed the original SQL source into `supabase/migrations/20261222085832_supplier_product_and_price_governance.sql`, matching the live applied migration version. The reconstruction includes permissions, role grants, supplier capability and audit tables, price-history extensions, validation triggers, RLS/revocations, and the five controlled RPCs. Its SQL syntax was validated in a transaction that was rolled back, leaving the live database unchanged. Clean-environment replay remains a release gate.
- Corrected the currency reference migration filename to `20261222090807_supplier_pricing_active_currency_reference.sql`, matching the live migration-history version. The previously mismatched filename was removed.
