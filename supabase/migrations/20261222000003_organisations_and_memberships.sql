
-- ============================================================
-- MAEL FOODS
-- Migration: 0003_organisations_and_memberships.sql
-- Document: MAEL-DB-MIG-0003
-- Purpose: Unified organisation master and memberships.
-- Platform: Supabase PostgreSQL
-- Status: Proposed; not yet executed.
-- Depends on:
--   0001_enterprise_foundation.sql
--   0002_identity_and_access.sql
-- ============================================================
-- ------------------------------------------------------------
-- 1. ORGANISATIONS MASTER
-- One record per legal/business entity.
-- Customer/supplier classification is stored separately.
-- ------------------------------------------------------------

CREATE TABLE org.organisations (
    organisation_id       UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    organisation_code     VARCHAR(50) NOT NULL UNIQUE,
    legal_name            VARCHAR(200) NOT NULL,
    trading_name          VARCHAR(200),

    organisation_type     VARCHAR(30) NOT NULL,
    legal_form            VARCHAR(50),

    country_of_registration_id UUID,
    registration_number   VARCHAR(100),
    tax_identification_number VARCHAR(100),

    incorporation_date    DATE,
    website_url           TEXT,

    organisation_status   VARCHAR(30) NOT NULL DEFAULT 'PENDING',
    onboarding_source     VARCHAR(30),

    created_at            TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_by            UUID,
    updated_at            TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_by            UUID,

    CONSTRAINT organisations_country_fk
        FOREIGN KEY (country_of_registration_id)
        REFERENCES core.countries(country_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisations_created_by_fk
        FOREIGN KEY (created_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisations_updated_by_fk
        FOREIGN KEY (updated_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisations_code_nonempty_ck
        CHECK (BTRIM(organisation_code) <> ''),

    CONSTRAINT organisations_legal_name_nonempty_ck
        CHECK (BTRIM(legal_name) <> ''),

    CONSTRAINT organisations_type_ck
        CHECK (
            organisation_type IN (
                'COMPANY',
                'SOLE_PROPRIETORSHIP',
                'PARTNERSHIP',
                'COOPERATIVE',
                'PUBLIC_INSTITUTION',
                'NON_PROFIT',
                'INDIVIDUAL_BUSINESS',
                'OTHER'
            )
        ),

    CONSTRAINT organisations_status_ck
        CHECK (
            organisation_status IN (
                'PENDING',
                'UNDER_REVIEW',
                'ACTIVE',
                'SUSPENDED',
                'REJECTED',
                'CLOSED'
            )
        ),

    CONSTRAINT organisations_onboarding_source_ck
        CHECK (
            onboarding_source IS NULL
            OR onboarding_source IN (
                'PUBLIC_WEBSITE',
                'INTERNAL',
                'REFERRAL',
                'IMPORT',
                'OTHER'
            )
        )
);

CREATE INDEX organisations_legal_name_idx
    ON org.organisations (LOWER(legal_name));

CREATE INDEX organisations_status_idx
    ON org.organisations (organisation_status);

CREATE INDEX organisations_registration_lookup_idx
    ON org.organisations (
        country_of_registration_id,
        registration_number
    )
    WHERE registration_number IS NOT NULL;

COMMENT ON TABLE org.organisations IS
'Unified legal/business entity master. An organisation may participate as a customer, supplier, or both.';

COMMENT ON COLUMN org.organisations.tax_identification_number IS
'Sensitive business identifier. Access must be restricted by backend authorisation and database security policies.';

-- Avoid duplicate registration numbers within the same
-- country when a registration number is provided.
CREATE UNIQUE INDEX organisations_registration_number_uq
    ON org.organisations (
        country_of_registration_id,
        registration_number
    )
    WHERE registration_number IS NOT NULL;

-- ------------------------------------------------------------
-- 2. ORGANISATION ROLES
-- An organisation can have multiple commercial roles.
-- ------------------------------------------------------------

CREATE TABLE org.organisation_roles (
    organisation_role_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    organisation_id      UUID NOT NULL,
    role_code            VARCHAR(30) NOT NULL,
    role_status          VARCHAR(20) NOT NULL DEFAULT 'PENDING',
    effective_from       DATE NOT NULL DEFAULT CURRENT_DATE,
    effective_to         DATE,
    approved_at          TIMESTAMPTZ,
    approved_by          UUID,
    created_at           TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_by           UUID,

    CONSTRAINT organisation_roles_organisation_fk
        FOREIGN KEY (organisation_id)
        REFERENCES org.organisations(organisation_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisation_roles_approved_by_fk
        FOREIGN KEY (approved_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisation_roles_created_by_fk
        FOREIGN KEY (created_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisation_roles_code_ck
        CHECK (role_code IN ('CUSTOMER', 'SUPPLIER')),

    CONSTRAINT organisation_roles_status_ck
        CHECK (
            role_status IN (
                'PENDING',
                'ACTIVE',
                'SUSPENDED',
                'REJECTED',
                'ENDED'
            )
        ),

    CONSTRAINT organisation_roles_valid_dates_ck
        CHECK (
            effective_to IS NULL
            OR effective_to >= effective_from
        ),

    CONSTRAINT organisation_roles_approval_pair_ck
        CHECK (
            (approved_at IS NULL AND approved_by IS NULL)
            OR
            (approved_at IS NOT NULL AND approved_by IS NOT NULL)
        ),

    CONSTRAINT organisation_roles_unique_start_uq
        UNIQUE (organisation_id, role_code, effective_from)
);

CREATE INDEX organisation_roles_lookup_idx
    ON org.organisation_roles (
        organisation_id,
        role_code,
        role_status
    );

-- Only one currently active role of each type per organisation.
CREATE UNIQUE INDEX organisation_roles_one_active_uq
    ON org.organisation_roles (organisation_id, role_code)
    WHERE role_status = 'ACTIVE'
      AND effective_to IS NULL;

COMMENT ON TABLE org.organisation_roles IS
'Effective-dated commercial classification. The same organisation may hold both CUSTOMER and SUPPLIER roles.';

-- ------------------------------------------------------------
-- 3. ORGANISATION CONTACTS
-- ------------------------------------------------------------

CREATE TABLE org.organisation_contacts (
    organisation_contact_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    organisation_id         UUID NOT NULL,

    contact_name            VARCHAR(160) NOT NULL,
    job_title               VARCHAR(120),
    department_name         VARCHAR(120),

    email_address           VARCHAR(254),
    phone_number            VARCHAR(30),
    alternative_phone       VARCHAR(30),

    contact_type            VARCHAR(30) NOT NULL DEFAULT 'GENERAL',
    is_primary              BOOLEAN NOT NULL DEFAULT FALSE,
    is_authorised_contact   BOOLEAN NOT NULL DEFAULT FALSE,

    effective_from          DATE NOT NULL DEFAULT CURRENT_DATE,
    effective_to            DATE,

    contact_status          VARCHAR(20) NOT NULL DEFAULT 'ACTIVE',

    created_at              TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_by              UUID,
    updated_at              TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_by              UUID,

    CONSTRAINT organisation_contacts_organisation_fk
        FOREIGN KEY (organisation_id)
        REFERENCES org.organisations(organisation_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisation_contacts_created_by_fk
        FOREIGN KEY (created_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisation_contacts_updated_by_fk
        FOREIGN KEY (updated_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisation_contacts_name_nonempty_ck
        CHECK (BTRIM(contact_name) <> ''),

    CONSTRAINT organisation_contacts_type_ck
        CHECK (
            contact_type IN (
                'GENERAL',
                'SALES',
                'PROCUREMENT',
                'FINANCE',
                'OPERATIONS',
                'MANAGEMENT',
                'LEGAL',
                'OTHER'
            )
        ),

    CONSTRAINT organisation_contacts_status_ck
        CHECK (
            contact_status IN (
                'ACTIVE',
                'INACTIVE',
                'LEFT_ORGANISATION'
            )
        ),

    CONSTRAINT organisation_contacts_valid_dates_ck
        CHECK (
            effective_to IS NULL
            OR effective_to >= effective_from
        ),

    CONSTRAINT organisation_contacts_email_format_ck
        CHECK (
            email_address IS NULL
            OR email_address ~* '^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$'
        )
);

CREATE INDEX organisation_contacts_organisation_idx
    ON org.organisation_contacts (organisation_id);

CREATE INDEX organisation_contacts_email_idx
    ON org.organisation_contacts (LOWER(email_address))
    WHERE email_address IS NOT NULL;

CREATE UNIQUE INDEX organisation_contacts_one_primary_uq
    ON org.organisation_contacts (organisation_id)
    WHERE is_primary = TRUE
      AND contact_status = 'ACTIVE'
      AND effective_to IS NULL;

-- ------------------------------------------------------------
-- 4. ORGANISATION ADDRESSES
-- Supports multiple addresses and address purposes.
-- ------------------------------------------------------------

CREATE TABLE org.organisation_addresses (
    organisation_address_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    organisation_id         UUID NOT NULL,

    address_type            VARCHAR(30) NOT NULL,
    address_label           VARCHAR(100),

    country_id              UUID NOT NULL,
    region_id               UUID,
    district_id             UUID,

    street_address          VARCHAR(200),
    building_name           VARCHAR(150),
    ward                    VARCHAR(120),
    postal_code             VARCHAR(30),
    po_box                  VARCHAR(50),

    latitude                NUMERIC(10,7),
    longitude               NUMERIC(10,7),

    is_primary              BOOLEAN NOT NULL DEFAULT FALSE,
    is_active               BOOLEAN NOT NULL DEFAULT TRUE,

    created_at              TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_by              UUID,
    updated_at              TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_by              UUID,

    CONSTRAINT organisation_addresses_organisation_fk
        FOREIGN KEY (organisation_id)
        REFERENCES org.organisations(organisation_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisation_addresses_country_fk
        FOREIGN KEY (country_id)
        REFERENCES core.countries(country_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisation_addresses_region_fk
        FOREIGN KEY (region_id)
        REFERENCES core.regions(region_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisation_addresses_district_fk
        FOREIGN KEY (district_id)
        REFERENCES core.districts(district_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisation_addresses_created_by_fk
        FOREIGN KEY (created_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisation_addresses_updated_by_fk
        FOREIGN KEY (updated_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisation_addresses_type_ck
        CHECK (
            address_type IN (
                'REGISTERED',
                'HEAD_OFFICE',
                'BILLING',
                'DELIVERY',
                'WAREHOUSE',
                'BRANCH',
                'OTHER'
            )
        ),

    CONSTRAINT organisation_addresses_latitude_ck
        CHECK (
            latitude IS NULL
            OR latitude BETWEEN -90 AND 90
        ),

    CONSTRAINT organisation_addresses_longitude_ck
        CHECK (
            longitude IS NULL
            OR longitude BETWEEN -180 AND 180
        )
);

CREATE INDEX organisation_addresses_organisation_idx
    ON org.organisation_addresses (organisation_id);

CREATE INDEX organisation_addresses_geography_idx
    ON org.organisation_addresses (country_id, region_id, district_id);

CREATE UNIQUE INDEX organisation_addresses_one_primary_uq
    ON org.organisation_addresses (organisation_id, address_type)
    WHERE is_primary = TRUE
      AND is_active = TRUE;

-- ------------------------------------------------------------
-- 5. ORGANISATION VERIFICATIONS
-- Stores due diligence and verification history.
-- ------------------------------------------------------------

CREATE TABLE org.organisation_verifications (
    organisation_verification_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    organisation_id              UUID NOT NULL,

    verification_type             VARCHAR(50) NOT NULL,
    verification_status           VARCHAR(25) NOT NULL DEFAULT 'PENDING',

    submitted_at                  TIMESTAMPTZ,
    reviewed_at                   TIMESTAMPTZ,
    reviewed_by                   UUID,

    valid_from                    DATE,
    valid_until                   DATE,

    verification_reference        VARCHAR(150),
    reviewer_notes                TEXT,

    created_at                    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_by                    UUID,

    CONSTRAINT organisation_verifications_organisation_fk
        FOREIGN KEY (organisation_id)
        REFERENCES org.organisations(organisation_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisation_verifications_reviewer_fk
        FOREIGN KEY (reviewed_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisation_verifications_created_by_fk
        FOREIGN KEY (created_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisation_verifications_type_ck
        CHECK (
            verification_type IN (
                'BUSINESS_REGISTRATION',
                'TAX_IDENTIFICATION',
                'BUSINESS_LICENCE',
                'BANK_ACCOUNT',
                'IDENTITY',
                'ADDRESS',
                'FOOD_SAFETY',
                'OTHER'
            )
        ),

    CONSTRAINT organisation_verifications_status_ck
        CHECK (
            verification_status IN (
                'PENDING',
                'IN_REVIEW',
                'VERIFIED',
                'REJECTED',
                'EXPIRED',
                'REVOKED'
            )
        ),

    CONSTRAINT organisation_verifications_valid_dates_ck
        CHECK (
            valid_until IS NULL
            OR valid_from IS NULL
            OR valid_until >= valid_from
        ),

    CONSTRAINT organisation_verifications_review_pair_ck
        CHECK (
            (reviewed_at IS NULL AND reviewed_by IS NULL)
            OR
            (reviewed_at IS NOT NULL AND reviewed_by IS NOT NULL)
        )
);

CREATE INDEX organisation_verifications_lookup_idx
    ON org.organisation_verifications (
        organisation_id,
        verification_type,
        verification_status
    );

-- ------------------------------------------------------------
-- 6. ORGANISATION AGREEMENTS
-- Agreement metadata; actual files live in private storage.
-- ------------------------------------------------------------

CREATE TABLE org.organisation_agreements (
    organisation_agreement_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    organisation_id           UUID NOT NULL,

    agreement_type            VARCHAR(50) NOT NULL,
    agreement_reference       VARCHAR(120),
    agreement_title           VARCHAR(200) NOT NULL,

    agreement_status          VARCHAR(25) NOT NULL DEFAULT 'DRAFT',

    effective_from            DATE,
    effective_to              DATE,

    signed_at                 TIMESTAMPTZ,
    signed_by_contact_id      UUID,

    created_at                TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_by                UUID,
    updated_at                TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_by                UUID,

    CONSTRAINT organisation_agreements_organisation_fk
        FOREIGN KEY (organisation_id)
        REFERENCES org.organisations(organisation_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisation_agreements_contact_fk
        FOREIGN KEY (signed_by_contact_id)
        REFERENCES org.organisation_contacts(organisation_contact_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisation_agreements_created_by_fk
        FOREIGN KEY (created_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisation_agreements_updated_by_fk
        FOREIGN KEY (updated_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisation_agreements_type_ck
        CHECK (
            agreement_type IN (
                'SUPPLIER_AGREEMENT',
                'CUSTOMER_AGREEMENT',
                'FRAMEWORK_AGREEMENT',
                'NON_DISCLOSURE',
                'SERVICE_AGREEMENT',
                'OTHER'
            )
        ),

    CONSTRAINT organisation_agreements_status_ck
        CHECK (
            agreement_status IN (
                'DRAFT',
                'UNDER_REVIEW',
                'APPROVED',
                'SIGNED',
                'ACTIVE',
                'EXPIRED',
                'TERMINATED',
                'REJECTED'
            )
        ),

    CONSTRAINT organisation_agreements_title_nonempty_ck
        CHECK (BTRIM(agreement_title) <> ''),

    CONSTRAINT organisation_agreements_valid_dates_ck
        CHECK (
            effective_to IS NULL
            OR effective_from IS NULL
            OR effective_to >= effective_from
        )
);

CREATE INDEX organisation_agreements_lookup_idx
    ON org.organisation_agreements (
        organisation_id,
        agreement_type,
        agreement_status
    );

-- ------------------------------------------------------------
-- 7. ORGANISATION MEMBERSHIPS
-- Connects application users to organisations.
-- ------------------------------------------------------------

CREATE TABLE org.organisation_memberships (
    organisation_membership_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    organisation_id            UUID NOT NULL,
    user_id                    UUID NOT NULL,

    membership_type            VARCHAR(30) NOT NULL DEFAULT 'STANDARD',
    membership_status          VARCHAR(20) NOT NULL DEFAULT 'PENDING',

    effective_from             TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    effective_to               TIMESTAMPTZ,

    invited_by                 UUID,
    approved_by                UUID,
    approved_at                TIMESTAMPTZ,

    revoked_by                 UUID,
    revoked_at                 TIMESTAMPTZ,
    revocation_reason          TEXT,

    created_at                 TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT organisation_memberships_organisation_fk
        FOREIGN KEY (organisation_id)
        REFERENCES org.organisations(organisation_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisation_memberships_user_fk
        FOREIGN KEY (user_id)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisation_memberships_invited_by_fk
        FOREIGN KEY (invited_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisation_memberships_approved_by_fk
        FOREIGN KEY (approved_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisation_memberships_revoked_by_fk
        FOREIGN KEY (revoked_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT organisation_memberships_type_ck
        CHECK (
            membership_type IN (
                'OWNER',
                'ADMINISTRATOR',
                'STANDARD',
                'FINANCE',
                'OPERATIONS',
                'VIEWER'
            )
        ),

    CONSTRAINT organisation_memberships_status_ck
        CHECK (
            membership_status IN (
                'PENDING',
                'ACTIVE',
                'SUSPENDED',
                'REVOKED',
                'EXPIRED'
            )
        ),

    CONSTRAINT organisation_memberships_valid_dates_ck
        CHECK (
            effective_to IS NULL
            OR effective_to > effective_from
        ),

    CONSTRAINT organisation_memberships_approval_pair_ck
        CHECK (
            (approved_by IS NULL AND approved_at IS NULL)
            OR
            (approved_by IS NOT NULL AND approved_at IS NOT NULL)
        ),

    CONSTRAINT organisation_memberships_revocation_pair_ck
        CHECK (
            (revoked_by IS NULL AND revoked_at IS NULL)
            OR
            (revoked_by IS NOT NULL AND revoked_at IS NOT NULL)
        )
);

CREATE INDEX organisation_memberships_user_idx
    ON org.organisation_memberships (user_id, membership_status);

CREATE INDEX organisation_memberships_organisation_idx
    ON org.organisation_memberships (organisation_id, membership_status);

-- Prevent duplicate currently active memberships.
CREATE UNIQUE INDEX organisation_memberships_one_active_uq
    ON org.organisation_memberships (organisation_id, user_id)
    WHERE membership_status = 'ACTIVE'
      AND effective_to IS NULL
      AND revoked_at IS NULL;

-- ------------------------------------------------------------
-- 8. COMPLETE USER ROLE ORGANISATION FOREIGN KEY
-- ------------------------------------------------------------

ALTER TABLE identity.user_roles
    ADD CONSTRAINT user_roles_organisation_fk
    FOREIGN KEY (organisation_id)
    REFERENCES org.organisations(organisation_id)
    ON DELETE RESTRICT;

-- ------------------------------------------------------------
-- 9. UPDATED-AT TRIGGER FUNCTION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION org.set_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at := NOW();
    RETURN NEW;
END;
$$;

CREATE TRIGGER organisations_set_updated_at_trg
BEFORE UPDATE ON org.organisations
FOR EACH ROW
EXECUTE FUNCTION org.set_updated_at();

CREATE TRIGGER organisation_contacts_set_updated_at_trg
BEFORE UPDATE ON org.organisation_contacts
FOR EACH ROW
EXECUTE FUNCTION org.set_updated_at();

CREATE TRIGGER organisation_addresses_set_updated_at_trg
BEFORE UPDATE ON org.organisation_addresses
FOR EACH ROW
EXECUTE FUNCTION org.set_updated_at();

CREATE TRIGGER organisation_agreements_set_updated_at_trg
BEFORE UPDATE ON org.organisation_agreements
FOR EACH ROW
EXECUTE FUNCTION org.set_updated_at();

-- ------------------------------------------------------------
-- 10. ROW LEVEL SECURITY
-- Policies and grants are introduced through the security
-- implementation. RLS is enabled immediately.
-- ------------------------------------------------------------

ALTER TABLE org.organisations ENABLE ROW LEVEL SECURITY;
ALTER TABLE org.organisation_roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE org.organisation_contacts ENABLE ROW LEVEL SECURITY;
ALTER TABLE org.organisation_addresses ENABLE ROW LEVEL SECURITY;
ALTER TABLE org.organisation_verifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE org.organisation_agreements ENABLE ROW LEVEL SECURITY;
ALTER TABLE org.organisation_memberships ENABLE ROW LEVEL SECURITY;
-- ============================================================
-- END OF MIGRATION 0003
-- ============================================================
-- Additional integrity controls applied with migration 0003.
CREATE OR REPLACE FUNCTION org.validate_organisation_role()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
 PERFORM 1 FROM org.organisations WHERE organisation_id=NEW.organisation_id FOR UPDATE;
 IF NEW.role_status='ACTIVE' AND (NEW.approved_at IS NULL OR NEW.approved_by IS NULL) THEN
  RAISE EXCEPTION 'An active organisation role requires an approval record';
 END IF;
 IF EXISTS (
  SELECT 1 FROM org.organisation_roles r
  WHERE r.organisation_id=NEW.organisation_id AND r.role_code=NEW.role_code
   AND r.organisation_role_id <> COALESCE(NEW.organisation_role_id,'00000000-0000-0000-0000-000000000000'::uuid)
   AND daterange(r.effective_from,COALESCE(r.effective_to+1,'infinity'::date),'[)')
       && daterange(NEW.effective_from,COALESCE(NEW.effective_to+1,'infinity'::date),'[)')
   AND r.role_status NOT IN ('REJECTED','ENDED') AND NEW.role_status NOT IN ('REJECTED','ENDED')
 ) THEN RAISE EXCEPTION 'Organisation role effective periods must not overlap'; END IF;
 RETURN NEW;
END; $$;
CREATE TRIGGER organisation_roles_integrity_trg BEFORE INSERT OR UPDATE ON org.organisation_roles
FOR EACH ROW EXECUTE FUNCTION org.validate_organisation_role();

CREATE OR REPLACE FUNCTION org.validate_primary_contact_period()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
 IF NEW.is_primary AND NEW.contact_status='ACTIVE' AND NEW.effective_to IS NULL THEN
  PERFORM 1 FROM org.organisations WHERE organisation_id=NEW.organisation_id FOR UPDATE;
  IF EXISTS (SELECT 1 FROM org.organisation_contacts c
   WHERE c.organisation_id=NEW.organisation_id
    AND c.organisation_contact_id<>COALESCE(NEW.organisation_contact_id,'00000000-0000-0000-0000-000000000000'::uuid)
    AND c.is_primary AND c.contact_status='ACTIVE' AND c.effective_to IS NULL)
  THEN RAISE EXCEPTION 'Only one active primary contact is permitted per organisation'; END IF;
 END IF;
 RETURN NEW;
END; $$;
CREATE TRIGGER organisation_contacts_primary_integrity_trg BEFORE INSERT OR UPDATE ON org.organisation_contacts
FOR EACH ROW EXECUTE FUNCTION org.validate_primary_contact_period();

CREATE OR REPLACE FUNCTION org.validate_address_geography()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
DECLARE v_region_country uuid; v_district_region uuid;
BEGIN
 IF NEW.region_id IS NOT NULL THEN
  SELECT country_id INTO v_region_country FROM core.regions WHERE region_id=NEW.region_id;
  IF NOT FOUND OR v_region_country<>NEW.country_id THEN RAISE EXCEPTION 'Selected region does not belong to selected country'; END IF;
 END IF;
 IF NEW.district_id IS NOT NULL THEN
  SELECT region_id INTO v_district_region FROM core.districts WHERE district_id=NEW.district_id;
  IF NOT FOUND OR NEW.region_id IS NULL OR v_district_region<>NEW.region_id THEN RAISE EXCEPTION 'Selected district does not belong to selected region'; END IF;
 END IF;
 RETURN NEW;
END; $$;
CREATE TRIGGER organisation_addresses_geography_trg
BEFORE INSERT OR UPDATE OF country_id,region_id,district_id ON org.organisation_addresses
FOR EACH ROW EXECUTE FUNCTION org.validate_address_geography();

CREATE OR REPLACE FUNCTION org.validate_agreement_signatory()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
 IF NEW.signed_by_contact_id IS NOT NULL AND NOT EXISTS (
  SELECT 1 FROM org.organisation_contacts c WHERE c.organisation_contact_id=NEW.signed_by_contact_id
   AND c.organisation_id=NEW.organisation_id
 ) THEN RAISE EXCEPTION 'Agreement signatory must belong to the same organisation'; END IF;
 RETURN NEW;
END; $$;
CREATE TRIGGER organisation_agreements_signatory_trg
BEFORE INSERT OR UPDATE OF organisation_id,signed_by_contact_id ON org.organisation_agreements
FOR EACH ROW EXECUTE FUNCTION org.validate_agreement_signatory();

ALTER TABLE org.organisation_memberships DROP CONSTRAINT organisation_memberships_type_ck;
ALTER TABLE org.organisation_memberships ADD CONSTRAINT organisation_memberships_type_ck CHECK (membership_type='STANDARD');
ALTER TABLE org.organisation_memberships ADD CONSTRAINT organisation_memberships_revocation_status_ck
CHECK ((membership_status='REVOKED' AND revoked_at IS NOT NULL AND revoked_by IS NOT NULL)
 OR (membership_status<>'REVOKED' AND revoked_at IS NULL AND revoked_by IS NULL));
