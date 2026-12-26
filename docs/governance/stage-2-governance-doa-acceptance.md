# Stage 2 — Governance and Delegation of Authority (DoA)

## Purpose

Implement a controlled governance framework for MAEL FOODS with clear decision rights, documented delegation, maker-checker controls, approval limits, escalation, and auditable decisions.

## Governance model

1. **Board of Directors** — strategic oversight; approves reserved matters and the Delegation of Authority policy; retains oversight of risk, major commitments, capital allocation, and executive performance.
2. **Executive Management** — Managing Director leads daily operations within Board-approved authority; department heads execute delegated responsibilities.
3. **Department Management** — functional managers approve only within their active role, department remit, and approved DoA thresholds.
4. **Officers and Assistants** — prepare and execute assigned work; cannot approve their own transactions or exercise management/Board powers unless separately assigned a permitted role.
5. **Internal Audit** — independent assurance, read-only access to evidence and audit trails, and functional reporting to the Board. Internal Audit must not initiate, process, or approve operational transactions it later audits.

## Mandatory control rules

- All approval authority is assigned to active roles, not job-title text or frontend visibility.
- Every approval decision requires an authenticated user, active role assignment, applicable permission, correct organisation scope, and an explanatory reason.
- A requester cannot approve or reject their own request.
- One user cannot approve multiple steps of the same transaction.
- A transaction must remain linked to the policy version under which it was submitted.
- Submitted purchase-order commercial terms are locked; approval checks compare the stored approval amount and currency with the purchase-order record.
- Amount bands may be repeated across sequential steps, but cannot overlap within the same transaction type, currency, and step.
- Each configured amount band must have a contiguous approval chain beginning at step 1 before a policy can be activated.
- Policy activation requires enough distinct active, correctly scoped approvers for every threshold.
- Policy changes are versioned; Board approval and activation are separate actions by different authorised Board members.
- Every policy lifecycle event and approval decision records the actor, time, decision, and reason.
- No approval amounts or monetary limits are pre-filled. The Board must approve the actual TZS and foreign-currency limits before the policy becomes operational.

## Current implementation coverage

- Policy draft creation, version numbering, threshold configuration, submission, Board decision, and separate activation are implemented in the existing governance module and database functions.
- Readiness reporting checks active, correctly scoped holders of each configured approval role.
- Purchase-order submission is linked to the active `PROCUREMENT_DOA` policy.
- Purchase-order decisions enforce maker-checker, role, organisation scope, and approval-step controls.
- This Stage 2 change permits a matching amount band to recur at different approval steps, checks the amount band again at decision time, verifies the purchase-order snapshot, and prevents activation of incomplete step chains.

## Acceptance test plan

Run in an isolated non-production database with disposable test users and test records. Do not use production staff accounts or real supplier transactions.

| Test | Expected result |
|---|---|
| Unauthenticated user calls a governance RPC | Denied |
| User without governance policy permission creates or edits a policy | Denied |
| Policy proposer attempts to submit their own proposal | Denied |
| Submitter attempts to approve the policy | Denied |
| Board approver attempts to approve their own proposal | Denied |
| Board approver attempts to activate the version they approved | Denied |
| A second, distinct non-overlapping amount band is configured at the same step | Accepted |
| Two amount bands overlap within the same transaction, currency and step | Rejected |
| The same amount band is saved again at the same step | Existing band updated, not duplicated |
| Same amount band is configured for step 1 and step 2 | Accepted |
| A configured amount band begins at step 2 or skips a step | Policy activation rejected |
| Required approver count exceeds active, correctly scoped role holders | Policy activation rejected |
| Requester or original purchase-order creator attempts to approve the purchase order | Denied |
| Approver lacks the exact active role assigned to the current step | Denied |
| Approver has the role in a different organisation scope | Denied |
| Purchase order amount or currency differs from the submitted approval snapshot | Decision rejected |
| Amount does not fit the current step's configured band | Decision rejected |
| Same user attempts to approve more than one step | Denied |
| Valid approval count is below the configured requirement | Request remains pending at the current step |
| Required approvals are complete and another step exists for the same band | Request advances to the next step |
| Final required step is approved | Request and purchase order become approved |
| Approval is rejected | Request is rejected and purchase order returns to draft for correction |
| Every decision is inspected in the audit register | Actor, step, decision, reason and timestamp are present |

## HR, identity and organisation-scope regression tests

These tests accompany migration `20261226100000_people_workspace_organisation_scope_hardening.sql`.
They must be executed with disposable authenticated identities in an isolated database.

| Test | Expected result |
|---|---|
| Unauthenticated caller requests the People workspace | Denied |
| MAEL-HQ HR Manager requests People workspace | Only active MAEL-HQ members and MAEL-HQ employee archive records returned |
| User with access to another organisation but no MAEL-HQ membership requests People workspace | Denied |
| MAEL-HQ HR Manager inspects role assignments | Only MAEL-HQ organisation roles and system-scope assignments are returned |
| HR Manager tries to create an employee for a non-member or deactivated profile | Denied |
| HR Manager tries to mark an employee EXITED or SUSPENDED through the ordinary employee editor | Denied; controlled offboarding workflow required |
| HR Manager creates or edits an employee record for an active MAEL-HQ member | Accepted and employee event recorded |
| HR Manager sets a manager who is not a current employee | Denied |
| HR Manager assigns a department head who is not an active MAEL-HQ member | Denied |
| HR Manager configures a reporting position in another department | Denied |
| HR Manager suspends an employee | Profile and staff access suspended, membership suspended, sessions invalidated |
| HR Manager reactivates a suspended employee | Profile and staff access restored, membership active, existing role grants remain |
| HR Manager terminates an employee | Employment EXITED, profile deactivated, staff access revoked, roles revoked, membership REVOKED, sessions deleted, event recorded |
| Terminated employee is viewed in the HR archive | Historical employee record remains visible to authorised HR users |
| Terminated employee attempts to sign in or call a protected RPC | Denied |
| HR Manager attempts to assign a role | Denied; role assignment remains restricted to an authorised Platform Administrator |
| Platform Administrator assigns an organisation role to a non-member | Denied |
| Platform Administrator attempts to assign a role with permissions they do not hold | Denied |
| User attempts to revoke a role outside MAEL-HQ scope | Denied |

The current role catalogue does not contain a distinct `DEPARTMENT_MANAGER` role. Department-head data is not a substitute for a complete department-scoped RBAC model. Department-manager record-level access must remain withheld until the role and backend scope controls are separately implemented and tested.

## Release gates and open decisions

- The Board must approve the actual monetary limits and reserved-matter schedule. Engineering must not invent these values.
- Departmental approval rights must be reviewed against the final approved organisation chart and role assignments.
- The end-to-end tests above must pass before Stage 2 is marked verified.
- The migration must be tested in a safe non-production database, reviewed, and only then considered for production.
- Production migration, policy activation, role changes, and live financial approvals require explicit authorisation.
