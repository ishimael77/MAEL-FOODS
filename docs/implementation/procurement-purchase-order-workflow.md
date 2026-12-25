# Procurement purchase-order workflow

## Scope delivered

The MAEL FOODS EMS now has a procurement workspace connected to the existing application navigation and Supabase project. The workspace includes a purchase-requisition register and draft creation alongside purchase-order drafts.

- Read-only register of purchase requisitions and purchase orders, plus active suppliers, products, units, currencies, supplier capabilities and approved supplier-price records.
- Create multi-line purchase-requisition drafts with department, business justification, required-by date, currency, estimated prices and preferred suppliers.
- Validate requested products, variants, units, preferred supplier eligibility and calculate estimated requisition value in PostgreSQL.
- Create multi-line purchase-order drafts for an active supplier.
- Submit a draft PO into a live, effective-dated `PROCUREMENT_DOA` approval policy; the system refuses submission if no Board-approved active policy or matching currency/amount threshold exists.
- Process multi-step approval decisions by the role assigned to each threshold, require a reason, block requester self-approval and prevent one person approving multiple steps of the same request.
- Issue only approved POs through a separate permission-controlled action.
- Require an active, approved supplier-product capability for every line.
- Support a current approved supplier-cost reference or a manual quotation price.
- When an approved supplier price is selected, the database validates supplier, product, currency, unit, effective dates, quantity breaks and exact unit price.
- Copy the approved supplier-price details and review metadata into an immutable-at-creation JSON snapshot on the purchase-order line.
- Store payment and delivery terms as purchase-order snapshots.
- Calculate line totals and order totals in PostgreSQL.
- Enforce supplier MOQ and MOQ unit through a database trigger.
- Keep drafts distinct from pending-approval, approved and issued purchase orders.
- Lock PO commercial header terms and line contents after submission; changes require a formally approved amendment workflow.

## Security

The database exposes `list_procurement_workspace()` and `create_purchase_order_draft(...)` as SECURITY DEFINER RPCs with an empty search path. Anonymous execution is revoked; authenticated invocation is granted, with explicit permission checks inside each function. Direct table access remains governed by the existing database grants and RLS posture.

Permissions introduced:
- `procurement.purchase_orders.read`
- `procurement.purchase_orders.create`
- `procurement.purchase_orders.submit`
- `procurement.purchase_orders.issue`
- `governance.approvals.decide`
- `procurement.purchase_requisitions.read`
- `procurement.purchase_requisitions.create`

They are assigned to PLATFORM_ADMIN and PROCUREMENT_MANAGER. The existing approval and amendment permission codes are not treated as sufficient evidence of a configured Delegation of Authority policy.

## Deliberate release boundary

PO approval is now connected to the active, Board-approved `PROCUREMENT_DOA` policy and its configured amount/currency thresholds. The system refuses to submit a PO until the policy exists and the amount falls within a configured step. Approvals are role-bound, reasoned and maker-checker controlled. Only an approved PO can be issued. Supplier communication itself is not automated by this workflow. Material changes after submission are blocked pending a formal amendment workflow.

The existing database includes requisition, RFQ, quotation, goods-receipt, quality, supplier-bill and supplier-payment tables, but this does not prove their full operational lifecycle is exposed through tested user workflows. Those processes still require controlled RPCs, screens and end-to-end verification.

## Verification

- The procurement workspace list RPC was executed with a valid PLATFORM_ADMIN identity claim inside a rolled-back transaction; all expected response keys were returned.
- The requisition-draft RPC's authentication/permission path and empty-line validation were exercised inside a rolled-back transaction.
- Permission scoping was tested by temporarily removing requisition-read grants inside a rolled-back transaction; requisition rows were omitted from the response.
- The draft-creation RPC's authentication/permission path and empty-line validation were exercised inside a rolled-back transaction.
- Verified both RPCs are SECURITY DEFINER, use an empty search path, deny anon execution and allow authenticated invocation.
- Supplier capability MOQ trigger is installed.
- PO submission, approval and issue RPCs were verified as SECURITY DEFINER with an empty search path; anonymous execution is revoked. The submit RPC's authentication/permission path and missing-PO guard were exercised in a rolled-back transaction.
- PO commercial headers and lines are locked after submission; line inserts are also blocked outside DRAFT status.
- GitHub Actions validates TypeScript and production build for the application branch. Check the latest workflow run before release.
- The live reference dataset currently contains no active suppliers, no active catalogue products, no active supplier capabilities and no approved supplier prices. Consequently, a genuine PO creation transaction cannot yet be completed with real MAEL FOODS master data. Do not insert invented suppliers or products to make the test appear successful.

## Release gates still open

- Configure and obtain Board approval for the initial `PROCUREMENT_DOA` policy; no default TSh thresholds have been invented.
- Complete approved-PO amendment workflow with versioned changes, re-approval and full history.
- Connect requisitions, RFQs, supplier quotations, goods receipt, quality disposition, supplier bills, AP settlement and GL posting into an end-to-end flow.
- Populate the catalogue and approved supplier master data using verified MAEL FOODS records.
- Run authenticated end-to-end tests with controlled fixtures and confirm inventory/accounting side effects.
- Complete the remaining EMS modules and role-based access tests.
- Deploy a preview and validate it before production cutover in the existing Vercel project.
