
-- ============================================================
-- MAEL FOODS
-- Migration: 0002_identity_and_access.sql
-- Document: MAEL-DB-MIG-0002
-- Purpose: Identity, RBAC and staff-login linkage.
-- Platform: Supabase PostgreSQL
-- Status: Proposed; not yet executed.
-- Depends on: 0001_enterprise_foundation.sql
-- ============================================================
-- ------------------------------------------------------------
-- 1. PROFILES
-- One profile per Supabase authentication user.
-- Authentication credentials remain in auth.users.
-- ------------------------------------------------------------

CREATE TABLE identity.profiles (
    user_id             UUID PRIMARY KEY,
    display_name        VARCHAR(160) NOT NULL,
    phone_number        VARCHAR(30),
    preferred_language  VARCHAR(10) NOT NULL DEFAULT 'en',
    profile_status      VARCHAR(20) NOT NULL DEFAULT 'ACTIVE',
    avatar_storage_path TEXT,
    last_seen_at        TIMESTAMPTZ,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT profiles_auth_user_fk
        FOREIGN KEY (user_id)
        REFERENCES auth.users(id)
        ON DELETE CASCADE,

    CONSTRAINT profiles_display_name_nonempty_ck
        CHECK (BTRIM(display_name) <> ''),

    CONSTRAINT profiles_language_ck
        CHECK (preferred_language IN ('en', 'sw')),

    CONSTRAINT profiles_status_ck
        CHECK (
            profile_status IN (
                'ACTIVE',
                'SUSPENDED',
                'DEACTIVATED'
            )
        )
);

COMMENT ON TABLE identity.profiles IS
'Application profile linked one-to-one with Supabase Auth. Credentials and authentication secrets are never stored here.';

-- ------------------------------------------------------------
-- 2. ROLE MASTER
-- A role is a named collection of permissions.
-- Scope determines whether it is system-wide or organisation-based.
-- ------------------------------------------------------------

CREATE TABLE identity.roles (
    role_id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    role_code           VARCHAR(80) NOT NULL UNIQUE,
    role_name           VARCHAR(150) NOT NULL,
    role_description    TEXT,
    scope_type          VARCHAR(20) NOT NULL,
    is_system_role      BOOLEAN NOT NULL DEFAULT FALSE,
    is_active           BOOLEAN NOT NULL DEFAULT TRUE,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT roles_code_nonempty_ck
        CHECK (BTRIM(role_code) <> ''),

    CONSTRAINT roles_name_nonempty_ck
        CHECK (BTRIM(role_name) <> ''),

    CONSTRAINT roles_scope_ck
        CHECK (scope_type IN ('SYSTEM', 'ORGANISATION'))
);

COMMENT ON TABLE identity.roles IS
'Role catalogue. A role groups permissions and has either system-wide or organisation-level scope.';

-- ------------------------------------------------------------
-- 3. PERMISSION MASTER
-- Permissions describe specific actions, not job titles.
-- ------------------------------------------------------------

CREATE TABLE identity.permissions (
    permission_id       UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    permission_code     VARCHAR(120) NOT NULL UNIQUE,
    permission_name     VARCHAR(160) NOT NULL,
    domain_code         VARCHAR(60) NOT NULL,
    resource_code       VARCHAR(80) NOT NULL,
    action_code         VARCHAR(60) NOT NULL,
    permission_description TEXT,
    is_sensitive        BOOLEAN NOT NULL DEFAULT FALSE,
    is_active           BOOLEAN NOT NULL DEFAULT TRUE,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT permissions_code_nonempty_ck
        CHECK (BTRIM(permission_code) <> ''),

    CONSTRAINT permissions_name_nonempty_ck
        CHECK (BTRIM(permission_name) <> ''),

    CONSTRAINT permissions_domain_nonempty_ck
        CHECK (BTRIM(domain_code) <> ''),

    CONSTRAINT permissions_resource_nonempty_ck
        CHECK (BTRIM(resource_code) <> ''),

    CONSTRAINT permissions_action_nonempty_ck
        CHECK (BTRIM(action_code) <> '')
);

CREATE INDEX permissions_domain_resource_idx
    ON identity.permissions(domain_code, resource_code);

COMMENT ON TABLE identity.permissions IS
'Central permission catalogue. Backend services must check permissions before performing protected operations.';

-- ------------------------------------------------------------
-- 4. ROLE-PERMISSION MAPPING
-- Many-to-many relationship.
-- ------------------------------------------------------------

CREATE TABLE identity.role_permissions (
    role_id             UUID NOT NULL,
    permission_id       UUID NOT NULL,
    granted_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    granted_by          UUID,

    CONSTRAINT role_permissions_pk
        PRIMARY KEY (role_id, permission_id),

    CONSTRAINT role_permissions_role_fk
        FOREIGN KEY (role_id)
        REFERENCES identity.roles(role_id)
        ON DELETE RESTRICT,

    CONSTRAINT role_permissions_permission_fk
        FOREIGN KEY (permission_id)
        REFERENCES identity.permissions(permission_id)
        ON DELETE RESTRICT,

    CONSTRAINT role_permissions_granted_by_fk
        FOREIGN KEY (granted_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT
);

CREATE INDEX role_permissions_permission_idx
    ON identity.role_permissions(permission_id);

-- ------------------------------------------------------------
-- 5. USER-ROLE ASSIGNMENTS
-- Effective-dated role assignments.
--
-- Organisation-level assignments contain organisation_id.
-- The FK to org.organisations is added in Migration 0003.
-- ------------------------------------------------------------

CREATE TABLE identity.user_roles (
    user_role_id        UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id             UUID NOT NULL,
    role_id             UUID NOT NULL,
    organisation_id     UUID,
    effective_from      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    effective_to        TIMESTAMPTZ,
    assigned_by         UUID,
    revoked_at          TIMESTAMPTZ,
    revoked_by          UUID,
    assignment_reason   TEXT,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT user_roles_user_fk
        FOREIGN KEY (user_id)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT user_roles_role_fk
        FOREIGN KEY (role_id)
        REFERENCES identity.roles(role_id)
        ON DELETE RESTRICT,

    CONSTRAINT user_roles_assigned_by_fk
        FOREIGN KEY (assigned_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT user_roles_revoked_by_fk
        FOREIGN KEY (revoked_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT user_roles_valid_dates_ck
        CHECK (
            effective_to IS NULL
            OR effective_to > effective_from
        ),

    CONSTRAINT user_roles_revocation_pair_ck
        CHECK (
            (revoked_at IS NULL AND revoked_by IS NULL)
            OR
            (revoked_at IS NOT NULL AND revoked_by IS NOT NULL)
        ),

    CONSTRAINT user_roles_revocation_after_start_ck
        CHECK (
            revoked_at IS NULL
            OR revoked_at >= effective_from
        )
);

CREATE INDEX user_roles_user_idx
    ON identity.user_roles(user_id);

CREATE INDEX user_roles_role_idx
    ON identity.user_roles(role_id);

CREATE INDEX user_roles_organisation_idx
    ON identity.user_roles(organisation_id)
    WHERE organisation_id IS NOT NULL;

-- Prevent duplicate open-ended, non-revoked assignments.
-- Historical and time-bounded assignments remain possible.
CREATE UNIQUE INDEX user_roles_open_assignment_uq
    ON identity.user_roles (
        user_id,
        role_id,
        COALESCE(organisation_id, '00000000-0000-0000-0000-000000000000'::UUID)
    )
    WHERE revoked_at IS NULL
      AND effective_to IS NULL;

-- ------------------------------------------------------------
-- 6. ROLE SCOPE VALIDATION
-- Enforces SYSTEM vs ORGANISATION role assignment.
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION identity.validate_user_role_scope()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_scope_type VARCHAR(20);
    v_role_active BOOLEAN;
BEGIN
    SELECT scope_type, is_active
      INTO v_scope_type, v_role_active
      FROM identity.roles
     WHERE role_id = NEW.role_id
     FOR SHARE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Role does not exist';
    END IF;

    IF NOT v_role_active THEN
        RAISE EXCEPTION 'Inactive role cannot be assigned';
    END IF;

    IF v_scope_type = 'SYSTEM' AND NEW.organisation_id IS NOT NULL THEN
        RAISE EXCEPTION
            'System-wide role must not contain organisation_id';
    END IF;

    IF v_scope_type = 'ORGANISATION' AND NEW.organisation_id IS NULL THEN
        RAISE EXCEPTION
            'Organisation-level role requires organisation_id';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER user_role_scope_validation_trg
BEFORE INSERT OR UPDATE OF role_id, organisation_id
ON identity.user_roles
FOR EACH ROW
EXECUTE FUNCTION identity.validate_user_role_scope();

-- ------------------------------------------------------------
-- 7. STAFF LOGIN LINK
-- HR employee records will be authoritative in the HR domain.
-- employee_id FK is added when HR tables are created.
-- ------------------------------------------------------------

CREATE TABLE identity.staff_profiles (
    staff_profile_id    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id             UUID NOT NULL UNIQUE,
    employee_id         UUID UNIQUE,
    staff_access_status VARCHAR(20) NOT NULL DEFAULT 'PENDING',
    linked_at           TIMESTAMPTZ,
    linked_by           UUID,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT staff_profiles_user_fk
        FOREIGN KEY (user_id)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT staff_profiles_linked_by_fk
        FOREIGN KEY (linked_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT staff_profiles_status_ck
        CHECK (
            staff_access_status IN (
                'PENDING',
                'ACTIVE',
                'SUSPENDED',
                'REVOKED'
            )
        ),

    CONSTRAINT staff_profiles_link_consistency_ck
        CHECK (
            (employee_id IS NULL AND linked_at IS NULL)
            OR
            (employee_id IS NOT NULL AND linked_at IS NOT NULL)
        )
);

COMMENT ON TABLE identity.staff_profiles IS
'Links an application login to an HR employee record. Employment details remain in the HR domain.';

-- ------------------------------------------------------------
-- 8. UPDATED-AT TRIGGER FUNCTION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION identity.set_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at := NOW();
    RETURN NEW;
END;
$$;

CREATE TRIGGER profiles_set_updated_at_trg
BEFORE UPDATE ON identity.profiles
FOR EACH ROW
EXECUTE FUNCTION identity.set_updated_at();

CREATE TRIGGER roles_set_updated_at_trg
BEFORE UPDATE ON identity.roles
FOR EACH ROW
EXECUTE FUNCTION identity.set_updated_at();

CREATE TRIGGER staff_profiles_set_updated_at_trg
BEFORE UPDATE ON identity.staff_profiles
FOR EACH ROW
EXECUTE FUNCTION identity.set_updated_at();

-- ------------------------------------------------------------
-- 9. ROW LEVEL SECURITY
--
-- Enable RLS immediately. Policies will be introduced through
-- the dedicated security design and migration sequence.
--
-- Until appropriate policies exist, ordinary client roles
-- cannot access these tables through RLS-protected queries.
-- ------------------------------------------------------------

ALTER TABLE identity.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE identity.roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE identity.permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE identity.role_permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE identity.user_roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE identity.staff_profiles ENABLE ROW LEVEL SECURITY;

-- Do not grant client access here.
-- Access grants and least-privilege policies are handled
-- by the security implementation and validation migrations.

-- ------------------------------------------------------------
-- 10. COMMENTS ON SECURITY BOUNDARIES
-- ------------------------------------------------------------

COMMENT ON TABLE identity.user_roles IS
'Effective-dated role assignments. Assignment, revocation and scope changes must be authorised and audited.';

COMMENT ON TABLE identity.staff_profiles IS
'Staff access linkage only; it is not the authoritative employee master.';

COMMENT ON COLUMN identity.profiles.avatar_storage_path IS
'Private storage object path only. Storage access policies are defined separately.';
-- ============================================================
-- END OF MIGRATION 0002
-- ============================================================