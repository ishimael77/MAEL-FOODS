## Current release checkpoint — 26 December 2026 (latest engineering update)

- Current engineering branch: `stage2/governance-doa-controls`.
- Latest change adds `20261226100000_people_workspace_organisation_scope_hardening.sql`.
- The new migration scopes People workspace reads and HR/role administration to MAEL-HQ; ties offboarding to organisation membership; and prevents ordinary employee editing from bypassing controlled suspension/termination.
- The migration is prepared but has **not** been applied or validated against an isolated PostgreSQL database.
- The latest earlier code checkpoint `ac8eb12c60effa594638fe5c5af27531439e6ae1` passed GitHub Actions (dependency audit threshold, role-based module tests, TypeScript validation and Vite production build). The latest HR migration and docs changes were committed after that run; their new CI run must complete before they can be described as passing.
- Stage 2 Vercel preview from the prior checkpoint is READY; a new preview is required for the HR hardening commit.
- Stage 1 PRs #4 and #5 and Stage 2 PR #6 remain open drafts; no merge or production deployment has occurred.
- No production migration, role change, Board policy, approval threshold or business record was created.

### Organisation and employee scope review

- Read-only inspection confirmed that the earlier People workspace function queried profiles without filtering to MAEL-HQ membership. The new migration adds membership scoping and preserves employee-record history for the HR archive.
- Read-only inspection confirmed HR Manager has create/read/update employee permissions but did not have the suspend permission required by the existing offboarding workflow. The new migration adds this permission only to the HR Manager role and keeps role assignment separate.
- The current role catalogue does not contain a distinct `DEPARTMENT_MANAGER` role. Department-head fields alone do not provide safe department-scoped RBAC. Department-level record access remains withheld pending a separate backend implementation and authenticated tests.
- Offboarding now intends to suspend or revoke the MAEL-HQ membership together with staff access, profile status, sessions, role assignments and audit history. This behaviour requires isolated-database tests before release.

### Latest live production data (read-only)

- MAEL-HQ organisation: one record, status PENDING.
- Active memberships: 3; active profiles: 2; active role assignments: 1.
- Employee records: 2 EXITED and 1 ONBOARDING.
- Active DoA policies: 0; active DoA thresholds: 0; pending approvals: 0.
- Product catalogue entries: 0; customer organisations: 0; supplier organisations: 0.

### Release decision

The source checks passed for the previous code checkpoint, but the latest HR migration has not yet been validated. MAEL FOODS remains **not production-ready**. Do not merge or deploy until the complete migration chain is validated in an isolated database, authenticated role-by-role acceptance tests pass, security issues are remediated, and Board/business setup decisions are complete.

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
