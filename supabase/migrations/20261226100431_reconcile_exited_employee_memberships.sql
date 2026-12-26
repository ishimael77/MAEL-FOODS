BEGIN;

-- Reconcile legacy terminated employees whose access was partly revoked
-- before the complete offboarding workflow was introduced. Preserve all
-- employee history and use the actor already recorded on the termination event.
UPDATE org.organisation_memberships membership
SET membership_status = 'REVOKED',
    revoked_at = COALESCE(membership.revoked_at, now()),
    revoked_by = termination.actor_user_id,
    revocation_reason = concat_ws(
      ' | ',
      NULLIF(membership.revocation_reason, ''),
      'Reconciled from existing EXITED employment record; organisation access revoked'
    )
FROM hr.employee_records employee
JOIN org.organisations organisation
  ON organisation.organisation_code = 'MAEL-HQ'
JOIN LATERAL (
  SELECT event.actor_user_id
  FROM hr.employee_events event
  WHERE event.user_id = employee.user_id
    AND event.event_type = 'EMPLOYMENT_TERMINATED'
  ORDER BY event.created_at DESC
  LIMIT 1
) termination ON true
WHERE membership.organisation_id = organisation.organisation_id
  AND membership.user_id = employee.user_id
  AND employee.employment_status = 'EXITED'
  AND membership.membership_status <> 'REVOKED';

COMMIT;
