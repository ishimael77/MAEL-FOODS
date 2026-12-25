-- MAEL FOODS EMS
-- Migration 0046: Register the internal MAEL FOODS tenant as provisional.
-- This is not evidence of BRELA incorporation, tax registration or trading approval.

BEGIN;

INSERT INTO org.organisations (
  organisation_code,
  legal_name,
  trading_name,
  organisation_type,
  organisation_status,
  onboarding_source
)
VALUES (
  'MAEL-HQ',
  'MAEL FOODS',
  'MAEL FOODS',
  'OTHER',
  'PENDING',
  'INTERNAL'
)
ON CONFLICT (organisation_code) DO NOTHING;

COMMENT ON TABLE org.organisations IS
'Organisation master register. PENDING internal records are provisional and do not assert legal incorporation or regulatory registration.';

COMMIT;
