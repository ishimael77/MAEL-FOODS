-- Allow every role with organisation verification read permission to open private verification files.
-- Keep storage private, UUID-scoped and permission-gated.
DROP POLICY IF EXISTS "Org verification read" ON storage.objects;

CREATE POLICY "Org verification read"
ON storage.objects
FOR SELECT
TO authenticated
USING (
  bucket_id = 'organisation-verification-documents'
  AND (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  AND EXISTS (
    SELECT 1
    FROM identity.current_user_permissions(NULL::uuid) p
    WHERE p.permission_code IN (
      'org.organisations.detail.read',
      'org.verifications.read',
      'org.verifications.review'
    )
  )
);
