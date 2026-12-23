# Supabase security review — 2026-12-23

## Scope
Reviewed the MAEL FOODS Supabase project security-advisor output, public SECURITY DEFINER RPC execution, public-schema RLS posture, organisation-verification storage policies, and the employee manager-position validation RPC.

## SECURITY DEFINER RPC review
The Supabase advisor reports 67 SECURITY DEFINER functions executable by the authenticated role.

A targeted catalogue query found:
- 67/67 have an empty function search path.
- 66/67 explicitly check `auth.uid()` in the function body.
- The remaining function, `public.current_user_permissions`, delegates to `identity.current_user_permissions`, which filters role assignments by `auth.uid()` and explicitly requires `auth.uid() IS NOT NULL`.
- The 67 functions are intended application RPCs. The business-operation RPCs check the relevant permission code; profile RPCs are scoped to the authenticated user's own profile.
- Therefore the advisor count is not, by itself, evidence of anonymous access or an authorization bypass. Do not revoke authenticated execution indiscriminately; doing so would break the EMS workflows. Re-run the advisor after future RPC changes and review any newly introduced function individually.

## RLS enabled without policies
The advisor reports 190 tables with RLS enabled and no policies. This is an informational finding where the intended access model is deny-by-default and access is mediated by controlled RPCs.
- A targeted query found no anon/authenticated table grants on public-schema tables with RLS enabled and no policies.
- Do not add broad policies just to silence this advisor. Add a policy only where direct table access is an intentional, documented interface.

## Organisation verification storage
The live Storage policies for the private `organisation-verification-documents` bucket are:
- INSERT: authenticated users with `org.verifications.manage`, UUID organisation folder prefix.
- SELECT: authenticated users with `org.organisations.detail.read` or `org.verifications.review`, UUID organisation folder prefix.
- DELETE: authenticated users with `org.verifications.review`, UUID organisation folder prefix.

The live policies match the main-branch storage hardening migration. The merged feature branch preserves that migration and the policy state.

## Employee reporting-line validation test
Executed a rolled-back negative test as an authenticated PLATFORM_ADMIN context:
- Attempted to assign a Procurement Manager as the manager for a Warehouse Officer position, whose configured reporting position is Warehouse Manager.
- The RPC rejected the assignment with the expected manager-position validation error.
- Verified no test employee record was written.
- Transaction was rolled back.

## Remaining release controls
- Supabase Auth leaked-password protection is disabled. The available project-management connector does not expose this Auth setting. An authorised project administrator must enable leaked-password protection in the Supabase Auth password-security settings before production release.
- No real employee invitation email or controlled employee login test has been performed; this requires an approved test recipient.
- No active Board-approved monetary DoA thresholds are configured. Purchase-order submission must remain blocked until the Board approves and activates the policy.
- Production deployment and domain cutover remain on hold pending full E2E verification and explicit approval.

## Review conclusion
No evidence was found that the 67 authenticated RPC warnings represent anonymous execution. Their authenticated access is part of the EMS design and is guarded by identity/permission or self-profile checks. The leaked-password setting and real-user E2E tests remain outstanding release gates.
