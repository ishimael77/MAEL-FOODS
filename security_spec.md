# Security Specification - MAEL Foods

## Data Invariants
1. A **User** profile must always have a valid `role` (Admin, Buyer, or Supplier).
2. A **Contract** must always have a `buyerId` and a `supplierId`. 
3. **Contracts** can only be created by **Buyers** or **Admins**.
4. **Buyers** can only see contracts where they are the `buyerId`.
5. **Suppliers** can only see contracts where they are the `supplierId`.
6. **Admins** have full access to all collections for management and audit purposes.
7. **Feedback** can be submitted by any signed-in user but only viewed by **Admins**.
8. Users cannot change their own `role` or `status` fields after creation (only Admins can).

## The Dirty Dozen Payloads (Rejection Tests)
1. **Malicious Role Escalation**: A user trying to set their role to 'Admin' during signup.
2. **Ghost Contract**: Creating a contract with a `totalValue` of -1000.
3. **PII Leak**: A non-admin user trying to list all users in the `users` collection.
4. **Contract Hijack**: A Buyer trying to update a contract's `supplierId` to point to themselves.
5. **Orphaned Feedback**: Feedback submitted with a fake `userId`.
6. **Stateless Update**: Updating a contract's `status` to a non-enum value like 'Broken'.
7. **Identity Spoofing**: User 'A' trying to update User 'B's profile.
8. **Resource Poisoning**: Injection of a 1MB string into a feedback document.
9. **Terminal Lock Bypass**: Modifying a contract that is already marked as 'Completed'.
10. **Shadow Field Injection**: Adding a hidden `isVerified: true` field to a user profile.
11. **Negative Payment**: Setting `totalValue` to a negative integer.
12. **Unverified Auth**: Accessing private data with a valid UID but `email_verified: false`.

## Test Runner (Conceptual)
The `firestore.rules` will be tested via ESLint and manual logic check before finalization.
