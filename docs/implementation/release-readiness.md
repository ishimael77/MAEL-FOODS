# MAEL FOODS EMS release readiness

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
- A READY preview exists for commit df114e2ff9a8cc90605ccf09c2e9512ca0422298.
- That preview is twelve commits behind the current branch head and does not include the latest document/settings screens. A new latest-commit preview has not been created because the deployment API previously hit the Hobby daily deployment limit.
- The existing production application must remain intact until a current preview is built, authenticated end-to-end testing passes, and cutover is approved.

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
