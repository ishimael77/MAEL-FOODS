## Current release checkpoint — 26 December 2026

- Engineering branch: `stage2/governance-doa-controls`.
- Latest reviewed branch commit: `563096d1c4017b9a5da97a2ceb144931e668ba9c`.
- Latest Vercel Stage 2 preview is READY: https://mael-foods-ataaarklj-ishimaelandrew-2329s-projects.vercel.app (preview only).
- GitHub Actions push and pull-request validation passed on the latest commit: dependency audit threshold, role-based module tests, TypeScript validation and Vite production build.
- Stage 1 PRs #4 and #5 and Stage 2 PR #6 remain open drafts. PR #6 has been updated with the latest governance and HR security work. No PR is merged.
- No production migration, production deployment, staff-role change, Board policy, approval threshold or business record has been created.

### Engineering changes in Stage 2

- DoA threshold storage supports multiple distinct, non-overlapping amount bands at the same approval step using a NULLS NOT DISTINCT unique index. Repeated bands across sequential steps remain supported.
- HR People workspace reads are scoped to active MAEL-HQ memberships, while employee history remains available to authorised HR users for the termination archive.
- Employee, department, position and role administration checks MAEL-HQ organisation scope.
- Ordinary employee editing cannot set SUSPENDED or EXITED; those states must use controlled offboarding.
- Offboarding updates employee status, profile, staff access, organisation membership, role assignments, sessions and employee-event audit history.
- HR Manager receives the narrowly required employee-suspension permission for controlled offboarding; role assignment remains restricted to Platform Administrator.
- Acceptance tests for DoA, HR, identity and organisation scope are documented.

### Verification limits

- GitHub Actions validates dependencies, role-based frontend tests, TypeScript and the Vite build. It does **not** execute the new SQL migrations.
- The latest SQL migrations have not been applied to a non-production PostgreSQL database and have not passed authenticated integration tests.
- The current role catalogue has no distinct `DEPARTMENT_MANAGER` role. Department-head data is not a substitute for backend department-scoped RBAC; department-level record access remains withheld.
- A READY Vercel preview confirms frontend build/deployment, not database/runtime correctness.

### Migration baseline blocker

- A clean local Supabase reset was attempted in GitHub Actions. It stopped at `20261222000012_stock_reservations_fefo.sql` because `sales.sales_orders` did not exist in the empty database.
- Production migration history contains applied version `20261222060931`, named `sales_pricing_quotations_orders`, but its source file is absent from the repository.
- Production catalog confirms the sales order and quotation tables exist. This is repository-to-production migration-history drift, not a proven failure of the Stage 1/Stage 2 migrations.
- The empty-database reset CI job was removed until the baseline is reconciled. The frontend dependency, test, TypeScript and build checks remain enabled.
- Full evidence and recovery steps: [Migration baseline reconciliation report](migration-baseline-gap.md).

### Live production checkpoint (read-only)

- MAEL-HQ organisation: one record, status PENDING.
- Active memberships: 3; active profiles: 2; active role assignments: 1.
- Employee records: 2 EXITED and 1 ONBOARDING.
- Active DoA policies: 0; active DoA thresholds: 0; pending approvals: 0.
- Product catalogue entries: 0; customer organisations: 0; supplier organisations: 0.
- Stage 1 and Stage 2 migrations remain unapplied in production.

### Security review (read-only)

- Supabase flags 76 authenticated-callable SECURITY DEFINER functions. A catalog inventory found 78 public SECURITY DEFINER functions, zero executable by anon, no missing search_path setting, 74 with explicit permission-check markers, 75 with auth.uid() markers, two self-service profile functions without permission-code checks, and one scheduled monitor function not executable by authenticated or anon. These are source-pattern findings, not a substitute for full semantic review of every function.
- Leaked-password protection remains disabled and should be enabled before production launch.
- Supabase reports 195 RLS-enabled tables without policies. A separate direct-grant check found the six tables with direct anon/authenticated table privileges were in the Supabase-managed `storage` schema. Do not blanket-revoke platform-managed grants.
- Performance advisories report 445 unindexed foreign keys and 105 unused indexes. Review by workload before making changes; do not blindly add or drop indexes.

### Release decision

MAEL FOODS is at a verified frontend release-candidate stage, **not production-ready**. Remaining blockers are isolated-database migration validation, authenticated role-by-role integration tests, department-scoped RBAC design, leaked-password protection, full function review, Board approval of DoA limits and reserved matters, and real customer/supplier/product/pricing/tax/warehouse setup. Keep the existing production application intact.


---


## Current release checkpoint — 26 December 2026

- Current engineering branch: `stage2/governance-doa-controls`.
- Reviewed commit: `56670e25ef2fd2b14473e963cc691beff5badc5b`.
- GitHub Actions passed for both push and pull-request validation on this commit: dependency audit threshold, role-based module tests, TypeScript validation and Vite production build.
- Current Vercel preview: https://mael-foods-a08hkbld7-ishimaelandrew-2329s-projects.vercel.app — READY, preview only.
- Stable branch preview alias: https://mael-foods-git-stage2-gove-4b21ba-ishimaelandrew-2329s-projects.vercel.app.
- Stage 1 PRs #4 and #5 and Stage 2 PR #6 remain open drafts; none has been merged.
- No production deployment or production migration has been performed.

### Latest production data checkpoint (read-only)

- MAEL-HQ organisation: one record, status PENDING.
- Active memberships: 3; active profiles: 2; active role assignments: 1.
- Employee records: 2 EXITED and 1 ONBOARDING; no ACTIVE, PROBATION or LEAVE records.
- Active DoA policies: 0; active DoA thresholds: 0; pending approvals: 0.
- Product catalogue entries: 0; customer organisations: 0; supplier organisations: 0.
- The two exited employee records are retained for audit history. The employee directory defaults to current staff (including onboarding) and provides a separate terminated archive; do not delete exited employee records.

### Latest security and performance advisories (read-only)

- 76 authenticated-callable SECURITY DEFINER functions require individual review. The inventory query found empty search_path configuration and visible authentication/authorisation guard patterns in the inspected public functions; this does not replace function-by-function review.
- Leaked-password protection is disabled and should be enabled before production launch.
- 195 RLS-enabled tables have no policies. This is an informational advisory requiring grant/access review; do not add broad policies or table grants without checking the intended access model.
- Performance advisories: 445 unindexed foreign keys and 105 unused indexes. Prioritise by query workload before changing indexes.
- No database health advisories were returned.

### Release decision

The source build and automated code checks pass, but MAEL FOODS is **not production-ready**. Stage 1 and Stage 2 database migrations have not been tested in an isolated database, authenticated role-by-role acceptance tests are outstanding, and business setup/Board decisions remain incomplete. Keep the existing production application intact.

---



## Build and repository

- Repository: ishimael77/MAEL-FOODS
- Implementation branch: foundation/mael-ems-rebuild
- Current branch head at this review: 749326f717a8e3981e8a6ed029c3208e1b518869
- GitHub Actions run 51027622446 completed successfully.
- TypeScript validation and Vite production build passed.
- npm audit reported zero vulnerabilities at the time of the run.
- Applied Supabase migration sources for the implementation batches are committed under supabase/migrations.

## Implemented workspaces

- Organisation onboarding, contacts, addresses, verification and private document register.
- Product catalogue and supplier capability/pricing review.
- Procurement requisitions, purchase-order draft, supplier price snapshot, DoA submission, role-bound multi-step approval and PO issue.
- Inventory read model and stock-control foundations.
- Sales register and quotation workflow using approved price references and documented tax snapshots.
- Finance read model for trial balance, receivables, payables, ageing, journals and bank reconciliation.
- Logistics dispatch, delivery and proof-of-delivery register.
- Board-controlled Delegation of Authority, policy audit history and 5×5 risk register.
- People/access register, management reporting and system reference settings.

## Verified controls

- Critical business RPCs use SECURITY DEFINER with an empty search_path.
- Anonymous execution is revoked; authenticated execution is permission-checked inside the functions.
- Critical transaction tables have no direct anon/authenticated table grants.
- Platform administrators cannot approve Board policy or decide transaction approvals.
- Purchase-order commercial terms and lines are locked after submission.
- Customer quotation creation requires an approved price reference and a documented Tanzania tax code/rate or exemption basis.
- Supplier-pricing SQL source was validated in a rolled-back transaction.
- Read-model RPCs were exercised under the authorised platform-admin identity; no business transactions were created by those tests.

## Vercel status

- Existing Vercel project: mael-foods.
- Production still points to the existing main-branch deployment; no production cutover has occurred.
- The current Stage 2 preview is READY for commit 56670e25ef2fd2b14473e963cc691beff5badc5b; see the current release checkpoint above.
- A READY preview proves the build/deploy completed; it does not prove authenticated workflows or database migrations are correct.
- The existing production application must remain intact until isolated database tests, authenticated end-to-end tests, business setup, and cutover approval are complete.

## Operational go-live blockers

The live database currently has zero active:
- customer organisations and supplier organisations;
- product catalogue entries;
- customer price lists and pricing agreements;
- Tanzania tax codes and documented tax rates;
- warehouses;
- active PROCUREMENT_DOA policy versions;
- Board-member role assignments.

These are business setup requirements, not values to invent in software. In particular, PO submission is intentionally blocked until the Board approves and activates PROCUREMENT_DOA thresholds. Quotations are intentionally blocked until Finance configures valid customer prices and legally supported tax treatment.

## Required release gates

1. Onboard and verify real suppliers and customers.
2. Approve the initial product catalogue and establish warehouses.
3. Configure approved supplier and customer pricing references.
4. Have Finance/tax advisers confirm the company's tax position and approve Tanzania tax codes/rates.
5. Have the Board approve the initial Delegation of Authority and assign authorised Board roles.
6. Build a current Vercel preview for the latest branch head.
7. Run authenticated browser end-to-end tests for login, role access, onboarding, procurement approval, receiving, stock allocation, delivery acceptance, invoicing, settlement and reporting.
8. Reconcile opening balances and migrate any required live data.
9. Promote the verified replacement to production in the existing mael-foods project, retaining a rollback path to the current production deployment.
