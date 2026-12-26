# MAEL FOODS EMS — Functional gap audit
Date: 26 December 2026
Branch reviewed: `stage2/governance-doa-controls`
Production database reviewed: `mael-foods-production`

## Verification performed
- Authenticated transaction tests for the Sales, Procurement, Inventory, Finance, Logistics, Governance, Organisations, Catalogue and Settings workspace read RPCs returned successfully. The transaction was rolled back.
- Cross-checked 58 unique literal Supabase RPC calls in 16 application modules against the production public function catalogue: no missing RPC names.
- Verified the production `invite-staff` Edge Function is ACTIVE (version 7). The Platform Administrator currently has both `identity.users.invite` and `hr.employees.create` permissions.
- Confirmed the live EMS domain `ems.maelfoods.com` is assigned to the `foundation/mael-ems-rebuild` branch. The newer Stage 2 work is a preview and is not yet the live domain build.
- Confirmed the login page on the foundation branch already contains a working show/hide password control in source.
- Supabase Auth logs contain Google OAuth callback errors `422: Signups not allowed for this instance` on 25 December, as well as successful Google sign-ins for the existing administrator. Public self-signup is intentionally disabled; invite-first employee account linking still needs an end-to-end staff acceptance test.
- No invitation audit event was found in the last 24 hours of available Auth audit logs. Therefore invitation email delivery cannot be certified from current logs.

## Confirmed functional gaps in the current frontend
These are missing workflows, not TypeScript/build failures:

| Module | What is present | What is still missing |
|---|---|---|
| Sales & Customers | Sales workspace read, quotation draft, quotation submit/approve/send actions, customer receipt capture and permission-controlled receipt-to-invoice allocation | Sales-order creation/conversion, customer invoice generation workflow UI, returns and credit-note UI |
| Procurement | Requisitions, purchase-order drafts, submit/issue actions | Supplier quotation evaluation, goods-receipt quality/disposition end-to-end UI, supplier-bill entry/approval/holds, supplier-credit-note and supplier-payment UI |
| Inventory | Stock view, goods receipt, adjustment requests | Full inspection/quarantine/release controls, reservation review/override UI, cycle count and adjustment approval/posting workflow |
| Logistics | Dispatch/delivery read views | Dispatch creation and assignment, posting, delivery confirmation, proof-of-delivery capture, failed/partial delivery handling |
| Finance | Finance workspace read view | Customer receipts/payments, supplier payments, journal preparation/approval/posting, bank statement import, reconciliation and exception resolution |
| System Settings | Settings read view | Controlled create/update/approve workflows for tax codes, numbering, payment terms and reference configuration |
| Reports & Analytics | Read-only cross-module reporting | Export/scheduled report delivery and complete KPI definitions/data coverage |

The Finance and Logistics components currently expose refresh/search controls only. They are not operational transaction workspaces yet. The Settings component is also read-only.

## Business and governance prerequisites
- Production business master data is not populated: product catalogue 0, customer organisations 0, supplier organisations 0 and warehouses 0 at the time checked.
- MAEL-HQ organisation status remains PENDING.
- Active DoA policies: 0; active thresholds: 0; pending approvals: 0. No monetary thresholds have been invented. Board approval is required before controlled approvals can operate.
- Department-scoped RBAC and assigned-officer queues remain withheld until the role model and data ownership are implemented.

## Production data correction completed
The two existing EXITED employee records had deactivated profiles and revoked role assignments but retained ACTIVE MAEL-HQ organisation memberships. A targeted, idempotent migration `20261226100431_reconcile_exited_employee_memberships` reconciled those memberships to REVOKED, using the actor already recorded in each termination event. Verification now shows:
- EXITED: 2 employees, 0 active memberships, 2 revoked memberships.
- ONBOARDING: 1 employee, 1 active membership, 0 revoked memberships.
- The existing ONBOARDING employee currently has no active system role assignment. The account therefore has no operational module access until an authorised administrator assigns the correct role. No role was guessed or assigned during this audit.
No employee records were deleted and no employee history was removed.

## Release position
The current EMS is an integrated foundation with working read workspaces and selected operational flows, but it is **not functionally complete**. The domain still points to the foundation branch. Do not switch production traffic until missing transaction workflows, staff invitation acceptance, role-by-role integration tests, the older migration baseline gap, security settings and business approvals are resolved.


## Follow-up implementation — customer receipt capture

- Added a Sales workspace **Record receipt** form, visible only to users with `sales.payments.record`.
- The form loads enabled currencies from the database, validates a positive amount and supported payment method, and creates a unique receipt/idempotency reference.
- Added migration `20261226101508_sales_customer_payment_rpc.sql` and applied it to the existing production Supabase project. The browser-facing RPC derives the actor from `auth.uid()`, checks `sales.payments.record`, calls the existing sales subledger function, and grants execution only to `authenticated` (not `anon` or `PUBLIC`).
- Verified the database function is SECURITY DEFINER with a fixed empty search path, `anon` cannot execute it, `authenticated` can execute it, and an unauthenticated invocation is rejected.
- The Stage 2 Vercel preview for commit `e19435bd11868f6ba31691fea1a8245fbfddc357` is READY. GitHub Actions run #311 passed dependency security audit, role-based module tests, TypeScript validation and production build.
- Successful receipt-to-invoice allocation and a full customer receipt test remain unverified because production customer master data is currently empty. No customer receipt or other financial transaction was created during this work.


## Follow-up implementation — customer receipt allocation

- Added `public.allocate_customer_payment`, a browser-facing RPC that derives the actor from `auth.uid()`, requires `sales.payments.allocate`, and delegates to the existing subledger allocation function. It is executable by authenticated users only; `anon` and `PUBLIC` are revoked.
- Added `public.list_customer_payment_allocation_invoices`, which returns only issued, non-voided invoices with a positive outstanding balance for the selected receipt's customer and currency. It requires both payment-read and allocation permissions.
- Added the Sales workspace allocation action for Finance Manager and Finance Officer roles. It reloads eligible invoices from the server and submits the selected amount through the permission-checked RPC. The database enforces customer/currency matching and prevents over-allocation.
- Migration `20261226113000_sales_customer_payment_allocation_rpc` is committed and applied to the production Supabase project. Post-apply verification confirms both functions are SECURITY DEFINER with an empty search path, executable by `authenticated`, and not executable by `anon`.
- The new frontend commit is `c5378dc30b48689c47e376749a35569f4777cdea`. GitHub Actions validation completed successfully and the MAEL FOODS Vercel preview deployment completed successfully. No payment or invoice was created or allocated during validation.
- End-to-end allocation against a real invoice remains untested because production customer and invoice master data is empty. The allocation workflow is not yet available on the live EMS domain until the reviewed Stage 2 branch is released through the approved cutover process.


## Follow-up implementation — invoice browser RPC foundation

- Added migration `20261226130000_sales_customer_invoice_browser_rpc.sql` on `stage2/governance-doa-controls`.
- Added an authenticated, permission-checked read RPC that lists only accepted delivery quantities that remain uninvoiced, with customer/order context and the remaining eligible quantity.
- Added an authenticated, permission-checked invoice creation RPC that derives the actor from `auth.uid()` and delegates to the existing invoicing engine. The underlying engine remains responsible for idempotency, accepted-delivery validation, order-line quantity limits and invoice ledger records.
- Both RPCs revoke execution from `PUBLIC` and `anon`; authenticated execution is granted. The invoice creation action additionally requires `sales.invoices.create`.
- This is a Stage 2 branch change only. It has not been applied to production. The UI integration, role assignment for invoice creation, SQL validation against an isolated database and end-to-end invoice test remain outstanding. No invoice or delivery data was created.


## Follow-up implementation — customer invoice UI

- Added an invoice issuance workflow to `src/components/SalesModule.tsx` on the Stage 2 branch.
- The form loads invoice-eligible delivery lines from the new server RPC, groups selection by one sales order per invoice, shows accepted/already-invoiced/remaining quantities, and submits a unique idempotency key.
- The browser cannot supply or override the acting user. The server RPC checks `sales.invoices.create`; the underlying engine validates accepted delivery status, prevents duplicate invoicing and enforces sales-order line quantity limits.
- The button is hidden unless the signed-in user has both invoice-read and invoice-create permissions. Current production role mapping does not assign `sales.invoices.create` to any role, so an authorised role assignment is still required before an employee can use the feature. No role mapping has been guessed.
- The frontend and RPC migration are committed to the Stage 2 branch only. Vercel preview checks were still pending at the time of this update. No production migration, invoice, customer, delivery or payment record was created. Full browser and database end-to-end testing remains outstanding.


## Follow-up implementation — customer returns and credit-note API foundation

- Added `20261226143000_sales_customer_returns_credit_notes_rpc.sql` on the Stage 2 branch.
- Adds permission codes for return creation/read/physical receipt/inspection and credit-note preparation/issue.
- Adds a scoped invoice-line lookup that reports previously returned and remaining returnable quantities on an issued, non-voided invoice.
- Adds authenticated wrappers for creating an idempotent return, recording receipt evidence, inspecting quantities/disposition, preparing a credit note from accepted quantities, and issuing the credit note.
- The wrappers derive the actor from `auth.uid()`; they do not accept a caller-supplied actor. The existing sales subledger functions continue to enforce quantity limits, valid status transitions, accounting calculations, and maker-checker (the credit-note preparer cannot issue their own note).
- All six RPCs revoke execution from `PUBLIC` and `anon`; authenticated execution is granted. The new permission codes are not automatically assigned to staff roles. The authorised administrator must assign them according to the approved role matrix before use; no role authority has been guessed.
- The invoice-line lookup excludes cancelled returns when calculating prior returned quantity.
- This remains a Stage 2 branch migration. It has not been applied to production. Return/credit-note frontend screens, isolated database migration validation, role-by-role checks and end-to-end testing remain outstanding. No customer return or credit note was created.


## Follow-up implementation — customer returns and credit notes UI

- Added a Returns & Credit Notes workspace to `src/components/SalesModule.tsx` on the Stage 2 branch.
- Staff with the relevant permissions can register a return against an issued invoice, see remaining returnable quantities, record physical receipt evidence, inspect each returned line (accepted/rejected quantities and disposition), prepare a credit note from accepted quantities, and issue a draft credit note only when the current user differs from its preparer.
- The UI calls the new server-side RPCs; it does not write directly to sales tables. The server and existing subledger functions remain authoritative for quantity/status/accounting validation.
- Permission checks hide unavailable actions. The new return/credit-note permission codes are not yet mapped to staff roles; authorised administration must assign the correct roles before operational use.
- Stage 2 source only. No production migration or deployment. GitHub-linked Vercel checks may report a build-rate-limit failure on the free account; this is an infrastructure limit and does not prove that the source build passed or failed. Local compile, SQL execution on an isolated database, and end-to-end testing remain required.


## Follow-up implementation — supplier quotation evaluation

- Added `20261226153000_procurement_supplier_quote_evaluation_rpc.sql` on Stage 2.
- Introduced dedicated `procurement.supplier_quotations.read` and `procurement.supplier_quotations.evaluate` permissions.
- Added a permission-scoped supplier quotation register with line details and evaluation history.
- Added an authenticated evaluation RPC. It validates score ranges, recommendation values, non-empty notes, and that the quotation is received and still valid. The acting user is derived from `auth.uid()`.
- Added a Procurement UI section to review quotations and record price, quality, delivery, compliance and optional overall scores, plus a documented recommendation.
- No score weighting has been invented because the Board/management has not approved evaluation weights. Scores are recorded as entered; the system does not calculate an overall score.
- An `AWARD` recommendation is advisory only. It does not award the supplier, create a PO, or bypass purchase-order approval and issuance.
- The new permissions are not assigned automatically. The authorised administrator must map them to approved roles.
- Stage 2 branch only. Migration not applied to production. No supplier quotations or evaluations were created. Isolated SQL validation, CI/build, role checks and browser E2E remain outstanding.


## Follow-up implementation — goods receipt capture

- Added `20261226160000_procurement_goods_receipt_candidates_rpc.sql` on Stage 2.
- Added a permission-scoped lookup for approved/issued/partially received purchase orders, outstanding PO-line quantities, active warehouses and active storage locations.
- Added a Procurement goods-receipt form that captures actual received quantities, supplier batch and internal lot references, manufacture/expiry dates, packaging condition, delivery references and receiving notes.
- The form calls the existing `create_goods_receipt` RPC with an idempotency key. The server verifies PO status, warehouse/location compatibility, line ownership, outstanding quantities and date validity.
- The receipt message makes clear that received goods are not available stock. They remain pending quality inspection; only independently reviewed and authorised quality disposition followed by controlled inventory posting can release eligible stock.
- No receiving warehouse, storage location or supplier receipt data has been created. Production master data is still empty. New lookup RPC and UI are Stage 2 only; isolated DB validation, role checks and browser E2E remain outstanding.


## Follow-up implementation — receipt completion status and supplier bills

- Added `20261226170000_procurement_receipt_quality_completion_status.sql`. It fixes a lifecycle gap in the existing database: receipt headers remained `RECEIVED` after quality disposition, while supplier-bill line validation required a completed receipt status. The new internal status synchroniser marks a receipt bill-eligible only after the full received quantity has been inspected, independently reviewed and fully disposition-authorised. It does not post stock.
- The public disposition authorisation RPC now refreshes the receipt completion status after the independent decision. Stock release remains a separate action through the existing inventory posting function.
- Added `20261226180000_procurement_supplier_bill_workflow_rpc.sql`: authenticated draft creation from matching PO and accepted receipt lines, server-side submit checks, documented bill holds and reasoned hold releases, plus a permission-scoped bill register. Approval is deliberately not exposed through a new shortcut because the existing internal approval function does not itself enforce the organisation's Delegation of Authority thresholds. Supplier bill approval must be wired to the central DoA engine first.
- Added `20261226190000_procurement_supplier_bill_candidates_rpc.sql` to return only accepted, authorised receipt quantities that have not already been billed.
- Added Procurement UI for supplier invoice capture, accepted quantity matching, PO-price matching, submission, and bill holds/releases. The bill form cannot override PO unit price; price variances require an approved PO amendment.
- New submit/hold permissions are not auto-assigned to staff roles. No monetary thresholds or approval roles have been invented.
- These migrations and screens are Stage 2 only. No production migration or supplier bill has been created. Full SQL migration execution on an isolated database, DoA approval wiring, role assignment and browser E2E remain outstanding.

## CI correction and verification

- The CI run for commit `88915357d559af2e7320c99ebd7ed3617d0e1c51` initially found a TypeScript inference error in the Sales invoice order selector. The selector was corrected with an explicit typed map.
- GitHub Actions run `51948990267` then completed successfully: dependency audit passed with zero reported vulnerabilities, role-based module access tests passed (5/5), TypeScript validation passed, and the Vite production build passed.
- The later supplier-bill and receipt-status UI changes were included in commit `9a264e8281244f81f5e5eabba7a8018160ad9397`. GitHub Actions run `51949497035` completed successfully for that commit: dependency audit, role-based module access tests, TypeScript validation and Vite production build all passed. SQL migrations were not executed by this CI run.
- Vercel deployments remain rate-limited on the free account; this does not change the separate GitHub Actions result.


## Supplier bill quantity hardening

- Added `20261226191000_procurement_bill_line_accepted_qty_guard.sql`.
- Before submission, the server now verifies cumulative billed quantity separately for each goods-receipt line against the accepted quantity on that exact line, in addition to the existing underlying PO-line cumulative quantity and PO price checks.
- This prevents shifting accepted quantities between different receipt lots/lines under the same PO.
- The submitter may prepare and submit their own draft; the actual bill approver must still be a different person under the existing maker-checker rule. No extra creator/submitter restriction has been added.


## Follow-up implementation — inventory FEFO reservations

- Added `20261226200000_inventory_sales_order_reservation_rpc.sql`.
- Adds a scoped candidate lookup for confirmed sales orders whose credit snapshot permits reservation, excluding orders with an existing active/partially released reservation.
- Adds an authenticated wrapper around the existing FEFO reservation engine. It derives the actor from `auth.uid()`, requires both inventory reservation and sales-order read permissions, and uses an idempotency key.
- Added a reservation form in the Inventory workspace. It allows selection of an eligible confirmed order and active warehouse; the server allocates eligible saleable lots by earliest expiry and rejects expired, quarantined or unavailable quantities.
- No reservation was created during development. Existing inventory master data is empty.
- GitHub Actions run `51949851306` for commit `159c1ae7c4cd73d558ac55d802cbdc31b5262cf2` passed: dependency audit, role access tests, TypeScript validation and Vite production build all succeeded.
- Remaining inventory work: reservation release/override workflow with auditable independent authorisation; cycle-count sessions; and a properly authorised adjustment approval/posting workflow. The database currently has no cycle-count tables or adjustment decision/posting RPC. We will not expose direct stock changes or invent DoA thresholds to fill this gap.
- Vercel deployments remain rate-limited on the free account; the successful GitHub Actions build is separate from Vercel deployment verification.


## Follow-up implementation — inventory cycle counts

- Added `20261226210000_inventory_cycle_count_workflow.sql` on Stage 2.
- Introduced cycle-count session and line tables with restricted direct access and permission-gated RPCs.
- Warehouse staff with cycle-count permissions can select stock scopes, start a count session, record physical quantities and submit a completed count.
- The system snapshots on-hand quantity when the session starts. Submission compares the current on-hand balance with the snapshot and refuses to proceed if stock moved during the count; this forces a recount rather than silently posting a stale variance.
- Variances are converted into ordinary pending inventory adjustment requests with a cycle-count reference. Matching lines are marked as matched. The count workflow itself never changes stock balances.
- Submission requires both cycle-count create and stock-adjust permissions. Resulting adjustment requests still need an independent approval and controlled inventory posting; no direct approval/posting shortcut or monetary threshold was added.
- Added cycle-count screens to the Inventory workspace: warehouse selection, scope selection, count entry, session register and submission.
- No physical count or adjustment request was created during development. SQL migration execution on an isolated database, role assignment, and E2E testing remain outstanding.


## Follow-up implementation — manual reservation release overrides

- Added `20261226220000_inventory_reservation_override_workflow.sql`.
- Extended reservation override records with explicit PENDING / APPROVED / REJECTED / APPLIED lifecycle, decision notes and application audit fields.
- Added separate permission-gated request, approve/reject and apply RPCs. The requester cannot approve/reject or apply their own override. Only MANUAL_RELEASE is exposed; REALLOCATE and PRIORITY_CHANGE remain unavailable until their business rules are designed.
- Applying an approved release locks the reservation, each allocation, lot balances and stock scopes; releases only the unconsumed/unreleased remainder; updates lot/scope reserved balances; and records the reason, approver and applier. It does not create or alter physical inventory movements.
- Added a reservation override register and actions to the Inventory workspace. A request does not change stock; an independent approval is required, then a separate apply action.
- No reservation or override was created during development. SQL migration execution on an isolated database, role assignment and end-to-end testing remain outstanding.


## Follow-up implementation — dispatch and proof of delivery

- Added `20261226230000_logistics_dispatch_delivery_workflows.sql` on Stage 2.
- Adds permission-scoped dispatch candidates from active reservations and wrappers for creating a READY dispatch, posting it through the inventory movement engine, listing outstanding dispatched quantities, and confirming customer delivery.
- Dispatch creation is reservation-backed: every dispatch line must belong to the selected reservation, sales order and warehouse, and cannot exceed its remaining unconsumed allocation. Driver name, phone, vehicle registration and planned dispatch time are required.
- Posting requires both logistics dispatch-post and inventory movement-post permissions. The existing posting engine consumes the reserved stock through a posted inventory movement and records an idempotency key.
- Delivery confirmation requires the delivery-confirm permission and records accepted, rejected and disputed quantities separately, with rejection/dispute reasons and a proof reference. The server enforces the remaining dispatched quantity and supports partial deliveries.
- Added Logistics UI for creating dispatches, posting ready dispatches, and confirming delivery.
- No dispatch or delivery was created during development. SQL migration execution on an isolated database, role mapping and browser E2E remain outstanding.


## Logistics dispatch concurrency guard

- Added `20261226231000_logistics_dispatch_duplicate_reservation_guard.sql`.
- The dispatch creation RPC locks the source reservation and refuses to create another READY dispatch against any allocation already referenced by an unposted READY dispatch. This prevents competing dispatch drafts from claiming the same reserved quantity; the existing posting engine remains the final stock-consumption authority.


## Logistics UI CI result

- GitHub Actions run `51950853314` for commit `3aac42c91726897474971edf1ff6d0d89a2a70e0` passed: dependency security audit, role-based module access tests, TypeScript validation and Vite production build.
- The later duplicate-dispatch guard is SQL-only and does not change the frontend build. The newest migration still requires isolated database execution and security validation.


## Follow-up implementation — supplier payments and Finance DoA

- Added `20261226240000_finance_supplier_payment_workflow.sql`: permission-scoped supplier/currency lookup, supplier payment register, idempotent request capture, Finance DoA submission, multi-step approval decisions, execution wrapper, and allocation to eligible approved bills.
- Added `20261226241000_finance_supplier_payment_allocation_guard.sql`: validates payment/bill supplier and currency match, maker-checker approval snapshot, and bill outstanding balance after payment allocations, supplier advances, credit notes and active holds.
- Added `20261226242000_finance_supplier_payment_approval_read_model.sql` to show the linked approval request and current step in the payment register.
- Added `20261226243000_finance_supplier_payment_idempotency.sql` so retrying the same payment request cannot create a duplicate payment.
- Added `20261226244000_finance_supplier_payment_allocation_idempotency.sql` so allocation retries cannot double-allocate, and the bill status is recalculated including payment, advance, credit-note and hold balances.
- Added Finance UI for recording supplier payment requests, submitting them to Finance DoA, recording authorised decisions, marking approved payments paid, and allocating paid amounts to matching approved bills.
- **Critical launch blocker confirmed:** the production database currently has no DoA policy versions and no finance ledger books. Therefore payment submission will be rejected until the Board-approved Finance DoA policy and thresholds are configured, and no ledger posting is available until the Finance ledger book is configured. This is intentional fail-closed behaviour. No payment, approval, transfer or allocation was created during development.
- New payment permissions are not assigned automatically. Approval actions require the existing governance approval permission plus the correctly scoped active role defined by the Board-approved threshold.
- These migrations and screens are Stage 2 only. Isolated SQL execution, role-by-role checks, Finance E2E and Board DoA/ledger configuration remain outstanding.


## Finance payment UI CI result

- GitHub Actions run `51951801362` for commit `6055a6c5ccec6d2b01349dc7e77f87dae0394084` passed: dependency audit, role-based module access tests, TypeScript validation and Vite production build.
- The additional Finance DoA threshold guard is SQL-only and does not change the frontend build. Finance SQL migrations have not been executed against an isolated database or production.


## Finance reporting export

- Added a permission-gated CSV export for the currently selected Finance report/register, including trial balance, receivables, payables, AP ageing, journals, bank reconciliation and supplier payments.
- Export is generated client-side from the rows already returned to the authorised Finance user. It does not broaden server data access.
- Scheduled report delivery, report definitions/KPI completeness and cross-department dashboards remain outstanding.


## System Settings — controlled tax configuration

- Added `20261226250000_system_tax_configuration_workflow.sql` and `20261226251000_tax_configuration_value_guard.sql`.
- Adds a tax configuration proposal register for new tax codes/rates and new rates on existing codes. Proposal requires an active country, valid rate basis/value, effective dates, legal reference and internal approval reference.
- Added separate propose, approve/reject and apply permissions. Requesters cannot approve or apply their own proposal; approvers cannot apply the same request. Tax codes/rates are inserted into active reference tables only after independent approval and a separate apply action.
- Added `20261226252000_tax_configuration_access_and_overlap_guard.sql`: read access is permission-scoped and application rejects overlapping active effective periods for the same tax code.
- Added Settings UI for proposals, independent approval/rejection and application. No tax rate, law reference or approval reference has been invented.
- No tax code or rate has been created. The feature is Stage 2 only; SQL migration execution, role mapping and legal/finance review remain outstanding. The system continues to block quotation issuance while no approved tax codes/rates are configured.


## Tax settings UI CI result

- GitHub Actions run `51952856109` for commit `8c6d47858fdf18b4a7bd78a32802c11b9ec9bf0e` passed: dependency security audit, role-based module access tests, TypeScript validation and Vite production build.
- The SQL migrations themselves are not executed by this CI workflow; database validation remains separate.


## System Settings — document numbering change control

- Added `20261226260000_system_sequence_change_workflow.sql`.
- Adds a proposal/independent approval/separate application lifecycle for document sequence prefix, digit width and reset policy.
- Applying a change preserves the current next-value counter and last-reset timestamp. The apply RPC checks that the original sequence settings still match the proposal snapshot, preventing stale proposals from overwriting newer configuration.
- Added a Numbering workspace to Settings with sequence register, change requests, approval/rejection and apply actions.
- No sequence was changed. Sequence permissions are not auto-assigned; SQL migration validation and role mapping remain outstanding.


## Numbering integration and CI caveat

- GitHub Actions run `51953281095` for commit `c9017c2d4b40d6414fcbbf8776e8f8323c787553` passed dependency audit, role access tests, TypeScript validation and Vite production build.
- The production `core.system_sequences` table currently contains zero configured sequences, and no existing frontend code references that table. The new proposal workflow controls sequence settings but is not yet wired into invoice/order/dispatch number generation. Do not treat numbering as complete or change live document numbering until the Board/management approves initial sequence definitions and generation is migrated to the server-side sequence allocator.
- Payment terms remain absent from the current database schema. Their data model, approval workflow and integration into Sales/Procurement remain outstanding.


## Procurement — supplier quotation capture and evaluation

- Added `20261226270000_procurement_supplier_quotation_workflow.sql`: permission-scoped supplier/product/unit/currency reference data, supplier quotation register, idempotent quotation capture with line-level prices/tax/freight/lead times/quality notes, and supplier quotation evaluation.
- The evaluation RPC validates component scores, stores evaluator and timestamp, records recommendation and notes, and moves the quotation through evaluation/shortlist/rejected states. An AWARD recommendation remains a recommendation only; it does not award business or issue a purchase order.
- Added quotation recording UI with multiple product lines and evaluation UI for authorised evaluators.
- GitHub Actions runs `51953950371` and `51953943054` for frontend commit `c3bb3089939278f2838cc7d50a8af1d1367d6144` passed dependency audit, role access tests, TypeScript validation and Vite production build.
- The database migration is Stage 2 only and has not been applied to production or validated on an isolated database. Supplier quote role permissions still require authorised role assignment. Separate award/PO conversion and multi-evaluator approval controls remain outstanding.


## Sales — approved quotation to order draft conversion

- Added `20261226280000_sales_order_from_approved_quotation.sql`.
- Adds an idempotent conversion from an approved, sent, unexpired quotation (or explicitly accepted quotation) to a DRAFT sales order using the current immutable quotation version and copied line/price/tax snapshots.
- The RPC requires an active customer organisation, rejects duplicate conversion and marks the source quotation CONVERTED only after the draft order is created.
- Added a Sales UI action for authorised order creators to create the draft from a sent quotation.
- This is not order confirmation: credit status remains NOT_CHECKED, no stock reservation is created, and no fulfilment is triggered. A credit-controlled order confirmation/approval workflow remains outstanding.


## Sales order conversion UI CI result

- GitHub Actions run `51954346271` for commit `c5f368f90133ba7478dbe6e81da99b989aef092a` passed dependency audit, role access tests, TypeScript validation and Vite production build.
- The database conversion migration is SQL-only and still requires isolated database validation.


## Procurement — quality control UI integration (Stage 2)

- Added `src/components/ProcurementQualityControl.tsx` and mounted it in the Procurement workspace.
- The interface uses the existing production RPCs for receipt/inspection workspace reads, inspector selection, inspection submission, independent review, disposition recommendation, separate disposition authorisation, and authorised stock posting.
- Inspection entry requires accepted + conditional + rejected + quarantined quantities to equal the inspected quantity. The database also enforces that cumulative inspected quantities do not exceed the receipt line.
- Stock posting is exposed only to users with inventory movement posting permission. The existing database function restricts posting to authorised ACCEPT dispositions, checks the destination is an active saleable location in the original receiving warehouse, enforces separation of duties, and uses an idempotency key. Conditional acceptance remains quarantined pending separately configured controls.
- No production records were created or changed by this UI work. No migration was applied. Role mappings and end-to-end testing with separate inspector, reviewer, recommender, authoriser and inventory poster accounts remain outstanding.
- The supplier-bill UI currently calls `list_supplier_bills_workspace`, `list_supplier_bill_candidates`, `create_supplier_bill_draft`, and public `submit_supplier_bill` RPCs. These names were not found in the production public function catalogue during this review; the underlying schema functions for submit/approve/hold exist only in the `procurement` schema. Treat supplier-bill creation/submission/approval as an API integration gap, not as verified functionality. A public authenticated wrapper and complete workspace/candidate/draft APIs must be validated before relying on the bill UI.
- GitHub Actions validation for commit `b36ff96ba0016122efcb624beb1ff63edd84e3e` was still in progress at the time of this audit update; TypeScript/build outcome is not yet known.


## Inventory — stock adjustment approval and posting

- Added `20261226290000_inventory_adjustment_approval_posting.sql` and `20261226291000_inventory_adjustment_read_and_locations.sql`.
- Stock adjustments now have a separate approval action and a separate posting action. Requesters cannot approve their own adjustment; posting must be performed by a third user distinct from both requester and approver.
- Posting creates an APPROVED inventory movement and delegates stock mutation to the existing inventory movement posting engine. Increases enter quarantine and require quality clearance; decreases cannot consume reserved, quarantined or unavailable lot quantity.
- Posting requires a specific inventory lot and an active storage location in the same warehouse. Requests without a lot cannot be posted until the adjustment is corrected through an authorised workflow.
- Added Inventory UI actions for approval/rejection and posting, including storage-location selection.
- No adjustment was approved or posted during development. SQL migration validation, role assignment and end-to-end testing remain outstanding.


## Inventory adjustment UI CI result

- GitHub Actions run `51954974687` for commit `2d53bd734345a22f787b4cb38a2eba9936f0c409` passed dependency audit, role access tests, TypeScript validation and Vite production build.
- The subsequent documentation-only commit does not change application code. The new SQL migrations are not exercised by frontend CI.


## Sales — customer account statements

- Added `20261226295000_sales_customer_statement_rpc.sql`.
- Adds a permission-scoped customer statement query with date range and currency filters, opening balance, issued invoices, received payments, issued credit notes, period debits/credits and running closing balance.
- Added a Customer Statements tab in Sales for authorised users. The statement includes receipts as customer account credits even when not fully allocated to an invoice, so unapplied receipts remain visible on the account.
- No statement was generated from production customer data during development; the current customer master data is empty. The SQL migration remains Stage 2 only and requires database validation.


## Customer statement UI CI result

- GitHub Actions run `51955251723` for commit `004fd3a8f0342cc0879333f055b231e98a47e0b3` passed dependency audit, role access tests, TypeScript validation and Vite production build.
- The statement SQL migration is not executed by frontend CI and still requires isolated database validation.


## Procurement — supplier bill API integration (Stage 2)

- Added `20261226290000_procurement_supplier_bill_workflow.sql` with authenticated, permission-scoped public APIs for supplier bill candidate listing, draft creation, workspace reads, submission, independent approval, hold placement and hold release.
- Bill candidates are limited to issued/partially received/fully received purchase orders and receipt quantities covered by authorised or applied ACCEPT quality dispositions. Candidate balances subtract quantities already billed, including drafts, to prevent duplicate billing.
- Draft capture validates the supplier invoice reference, PO ownership, receipt-line/PO-line relationship, accepted unbilled quantity and non-negative monetary components. It snapshots descriptions and calculates draft totals; submission delegates to the existing subledger validation, which checks accepted/ordered cumulative quantities and exact PO unit-price match.
- Added public wrappers that derive the actor from `auth.uid()`, check distinct permissions, and invoke the existing SECURITY DEFINER procurement functions. The existing bill approval function prohibits the submitter from approving their own bill. Hold placement and release require documented reasons.
- Added the independent bill approval action to the Procurement UI. The UI now calls the new public API names consistently.
- Production schema inspection found the underlying submit/approve/hold/release routines but no matching public wrappers or public candidate/workspace/draft functions. The new SQL migration remains Stage 2 only: it has NOT been applied to production and has not been executed against an isolated database. SQL runtime validation, authenticated role-by-role integration tests, and permission-to-role assignment remain outstanding.
- CI initially caught an unrelated existing Sales TypeScript error (`canStatementRead` was referenced without a declaration). The unsupported Customer Statements tab was hidden until its permission and API exist. GitHub Actions run `51955344061` for commit `36d971ae970901b071bde9c8c126d5fb6d848d82` passed dependency audit, role-based module tests, TypeScript validation and Vite production build. The subsequent SQL-only draft-total adjustment is commit `9e48206ee8e511f242657eccbf9c792ceb9f6d35`; its CI run was queued at the time of this note.


## Procurement — supplier bill and goods-receipt RPC completion

- Added `20261226300000_procurement_supplier_bill_workflow.sql`.
- Exposes the existing receiving workspace through a supplier receipt candidate RPC, adds supplier bill candidate lookup based only on accepted/applied quality dispositions, and adds supplier bill draft creation against actual goods receipt lines.
- Bill creation locks receipt lines, prevents overbilling accepted quantities, enforces supplier invoice uniqueness, and rejects unit-price variance from the approved purchase order price until a separate variance workflow exists.
- Adds permission-scoped supplier bill register, submit and independent approval wrappers, and hold/release wrappers. Bill balance calculations include payments, supplier credit notes, advances and active holds.
- The Procurement UI already contained bill creation, approval and hold forms; the missing server RPCs are now added on Stage 2.
- These SQL changes have not been executed against an isolated database or production. Supplier bill permissions still require role mapping, and price variance approval remains outstanding.


## Stage 2 integration update — 26 December 2026

The following updates supersede earlier notes above where they describe missing supplier-bill wrappers or a purchase-order-only Governance approval screen:

- Added `20261226305000_procurement_supplier_bill_doa_approval.sql`. Supplier bill submission now requires an active `PROCUREMENT_DOA` policy and a complete matching `SUPPLIER_BILL` approval chain for the bill amount and currency. Decisions require the configured active approver role, correct MAEL-HQ/system scope, a reason, maker-checker separation and distinct approvers across steps. Rejected bills are voided with an audit event; corrections must be entered as a new draft.
- Added `20261226306000_procurement_supplier_bill_doa_read_model.sql`. The supplier bill register now includes its approval request, status and current step.
- Added `20261226307000_finance_supplier_payment_settlement_reference.sql`. Supplier payment execution now requires a settlement reference (bank transaction ID, cash receipt or mobile-money transaction reference) and an approved payment. The previous reference-free public mark-paid endpoint is disabled. The finance workspace exposes the settlement reference.
- Governance threshold setup now explicitly supports `PURCHASE_ORDER`, `SUPPLIER_BILL` and `SUPPLIER_PAYMENT`. The central Governance approval register routes each supported transaction to its own server-side decision RPC.
- Added `20261226308000_governance_assigned_approval_visibility.sql`. Users with decision permission but without broad approval-read permission see only pending approvals assigned to their active, correctly scoped role, plus the history of requests they have acted on. Users with the separate broad approval-read permission retain the full register.
- Governance UI readiness checks are not called for approver-only users; this avoids requiring policy-management permissions merely to process an assigned approval.
- Added a module-access regression test proving a decision-only user can open Governance but does not thereby gain Finance, Procurement or HR access.
- Fixed the supplier-bill submission wrapper to call the actual secured `procurement.submit_supplier_bill(uuid, uuid)` routine. The earlier public RPC name was not a production function and is no longer used by the updated UI.

### Verification and release status for this update

- Migrations `20261226305000` through `20261226308000` were applied inside a single SQL transaction against the current production schema for DDL, privilege and reference validation; the transaction was rolled back. No business rows, roles, policies, approvals or payments were created or changed.
- The SQL dry run confirmed authenticated execution grants and denied anonymous execution for the new supplier-bill, payment-settlement and Governance RPCs.
- A rollback-only database integration test used an active profile without a system role, temporarily gave it MAEL-HQ membership and an active Procurement Manager role, and verified that it received `governance.approvals.decide` but not `governance.approvals.read`; it could see its assigned pending supplier-bill request but received no policy or risk-register data. The temporary membership, role assignment, policy, threshold and approval request were all rolled back.
- GitHub Actions run `51967791518` was triggered for the Governance assigned-approval visibility update; the final result must be checked before release.
- These Stage 2 migrations are not recorded in the production migration history and have not been applied to production. The live EMS domain remains on its existing production branch. The Stage 2 PR remains a draft and depends on the Stage 1 branch/PR chain.

### Remaining release blockers (not engineering defaults)

- No active `PROCUREMENT_DOA` or `FINANCE_DOA` policy and no approval thresholds were present in production at the last check. The Board must approve actual monetary limits, roles and reserved matters; no amounts or role assignments have been invented.
- Employee role assignments, Board appointments and independent approval-role holders must be completed by an authorised administrator.
- Department-level record ownership/scope remains incomplete; broad department data access must stay withheld until task ownership and row-level controls are implemented.
- The clean-database migration baseline still has the documented dependency-order issue around `20261222060931_sales_pricing_quotations_orders`; production-applied history and repository source need a verified baseline reconciliation before a clean reset can be certified.
- Invitation email delivery and invite-first Google OAuth account linking still require an end-to-end test with a real invited employee. Public self-signup must remain disabled.
- Leaked-password protection must be enabled before launch.
- Finance still needs full journal preparation/approval/posting and bank-statement import/reconciliation UI; Settings reference data, payment terms, complete reporting and end-to-end operational workflows also require further implementation and acceptance tests.
- Supplier bill, supplier payment, internal audit and other newly added Stage 2 migrations still require isolated non-production runtime tests with disposable roles and records. Frontend CI does not substitute for these database acceptance tests.
- Do not apply these migrations, merge the PR, create business transactions, or move the live domain until the dependency chain, isolated database tests, authorised role/policy setup and full release acceptance have passed.


## Finance — general-ledger journal lifecycle (Stage 2)

- Added `20261226309000_finance_journal_lifecycle_rpc.sql` with MAEL-HQ-scoped authenticated wrappers for journal detail, submit, approve, post and reversal creation.
- The Finance workspace now opens a journal review panel with account-level debit/credit lines, source currency, exchange rate, functional currency totals and workflow actors.
- Draft journals can be submitted only by users with journal-preparation authority. Submitted journals require a separate approver and a documented reason. Posting is a separate permission and delegates to the existing posting routine, which enforces balanced lines and an open fiscal period.
- Reversals can only be initiated for posted journals. They create a separate reversal draft; the original posted journal is not edited. The Finance Manager role receives only the permission to initiate a reversal request; approval and posting remain separate duties.
- The public RPCs deny anonymous execution and derive the actor from `auth.uid()`. Journal IDs are checked against the MAEL-HQ ledger before any lifecycle action.
- SQL migration and privilege/role-mapping assertions passed inside a transaction and were rolled back. No journal was created, approved, posted or reversed.
- GitHub Actions run `51968817912` (run #632) completed successfully: dependency audit, role-based module access tests, TypeScript validation and Vite production build all passed.

### Remaining Finance gaps

- The new UI manages existing subledger-generated journal drafts and their lifecycle. A manual journal line-entry form and full chart-of-accounts/fiscal-period administration are still outstanding.
- Bank statement import, matching, exception resolution and reconciliation approval UI remain outstanding. The existing database controls are present, but the frontend is still a read register.
- These workflows require isolated end-to-end tests with distinct preparer, approver and poster accounts. Do not apply the migration or post live journals during development.

## Finance implementation — manual journal preparation

- Added migration `20261226310000_finance_manual_journal_entry_rpc.sql` with authenticated MAEL-HQ-scoped reference-data and manual journal draft RPCs.
- Manual journal creation derives the actor from `auth.uid()`, requires `finance.journals.create`, selects the active MAEL-HQ ledger and an open fiscal period, and validates active posting accounts, currencies, positive exchange rates, functional-currency conversion, line count and balanced functional-currency totals.
- Journal header, lines and an audit event are created atomically as a `DRAFT`. The existing independent submit, approve and post workflow remains unchanged; the form cannot post directly.
- Added the Finance **New manual journal** form with account/currency lookup, dynamic debit/credit lines, exchange-rate capture and server-side validation.
- The migration passed a rollback-only execution against the existing production schema. Additional privilege assertions passed: anonymous execution is denied and authenticated execution is granted. No journal was created and no production schema change was retained.
- GitHub Actions run for commit `d11cb0a46bd35bb717e856f0a3540a3a4f865ce1` passed the dependency audit, role-based module tests, TypeScript validation and Vite production build.
- This remains on the Stage 2 branch. It has not been applied to production or deployed to `ems.maelfoods.com`.
- Bank statement import, transaction matching, exception resolution and reconciliation approval still need their frontend/API integration. The existing database tables and service-only reconciliation engine are not yet exposed as safe employee workflows.
- The Vercel preview check for the manual-journal UI commit was blocked by the account deployment-rate limit (`api-deployments-free-per-day`). The GitHub Actions build passed, but this UI commit has not been deployed to a preview for browser verification.
