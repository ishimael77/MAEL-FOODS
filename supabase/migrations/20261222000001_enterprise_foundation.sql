
-- ============================================================
-- MAEL FOODS
-- Migration: 0001_enterprise_foundation.sql
-- Document: MAEL-DB-MIG-0001
-- Purpose: Establish shared enterprise reference data.
-- PostgreSQL: 13+
-- Status: Reviewed baseline; pending explicit database-application approval.
-- ============================================================
-- ------------------------------------------------------------
-- 1. LOGICAL DATABASE SCHEMAS
-- ------------------------------------------------------------

CREATE SCHEMA IF NOT EXISTS core;
CREATE SCHEMA IF NOT EXISTS identity;
CREATE SCHEMA IF NOT EXISTS org;
CREATE SCHEMA IF NOT EXISTS catalog;
CREATE SCHEMA IF NOT EXISTS crm;
CREATE SCHEMA IF NOT EXISTS sales;
CREATE SCHEMA IF NOT EXISTS procurement;
CREATE SCHEMA IF NOT EXISTS inventory;
CREATE SCHEMA IF NOT EXISTS logistics;
CREATE SCHEMA IF NOT EXISTS finance;
CREATE SCHEMA IF NOT EXISTS hr;
CREATE SCHEMA IF NOT EXISTS assets;
CREATE SCHEMA IF NOT EXISTS governance;
CREATE SCHEMA IF NOT EXISTS risk;
CREATE SCHEMA IF NOT EXISTS audit;
CREATE SCHEMA IF NOT EXISTS documents;
CREATE SCHEMA IF NOT EXISTS platform;
CREATE SCHEMA IF NOT EXISTS bi;

-- Domain schemas are not intended for unrestricted public access.
REVOKE ALL ON SCHEMA core, identity, org, catalog, crm, sales,
    procurement, inventory, logistics, finance, hr, assets,
    governance, risk, audit, documents, platform, bi
FROM PUBLIC;

-- ------------------------------------------------------------
-- 2. CURRENCY MASTER
-- ------------------------------------------------------------

CREATE TABLE core.currencies (
    currency_code       VARCHAR(3) PRIMARY KEY,
    currency_name       VARCHAR(100) NOT NULL,
    minor_unit_digits   SMALLINT NOT NULL DEFAULT 2,
    is_active           BOOLEAN NOT NULL DEFAULT TRUE,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT currencies_code_format_ck
        CHECK (currency_code ~ '^[A-Z]{3}$'),

    CONSTRAINT currencies_minor_digits_ck
        CHECK (minor_unit_digits BETWEEN 0 AND 4),

    CONSTRAINT currencies_name_nonempty_ck
        CHECK (BTRIM(currency_name) <> '')
);

COMMENT ON TABLE core.currencies IS
'Controlled currency reference master. Monetary transactions must reference a valid currency code.';

-- Initial currencies. Expand the master using an approved ISO 4217 dataset.
INSERT INTO core.currencies
    (currency_code, currency_name, minor_unit_digits)
VALUES
    ('TZS', 'Tanzanian Shilling', 2),
    ('USD', 'United States Dollar', 2),
    ('EUR', 'Euro', 2),
    ('GBP', 'Pound Sterling', 2)
ON CONFLICT (currency_code) DO NOTHING;

-- ------------------------------------------------------------
-- 3. FOREIGN EXCHANGE RATES
-- ------------------------------------------------------------

CREATE TABLE core.exchange_rates (
    exchange_rate_id    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    base_currency_code  VARCHAR(3) NOT NULL,
    quote_currency_code VARCHAR(3) NOT NULL,
    exchange_rate       NUMERIC(20,10) NOT NULL,
    effective_at        TIMESTAMPTZ NOT NULL,
    source_name         VARCHAR(150) NOT NULL,
    source_reference    VARCHAR(255),
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_by          UUID,

    CONSTRAINT exchange_rates_base_currency_fk
        FOREIGN KEY (base_currency_code)
        REFERENCES core.currencies(currency_code)
        ON DELETE RESTRICT,

    CONSTRAINT exchange_rates_quote_currency_fk
        FOREIGN KEY (quote_currency_code)
        REFERENCES core.currencies(currency_code)
        ON DELETE RESTRICT,

    CONSTRAINT exchange_rates_distinct_currency_ck
        CHECK (base_currency_code <> quote_currency_code),

    CONSTRAINT exchange_rates_positive_rate_ck
        CHECK (exchange_rate > 0),

    CONSTRAINT exchange_rates_source_nonempty_ck
        CHECK (BTRIM(source_name) <> ''),

    CONSTRAINT exchange_rates_unique_effective_source_uq
        UNIQUE (
            base_currency_code,
            quote_currency_code,
            effective_at,
            source_name
        )
);

CREATE INDEX exchange_rates_lookup_idx
    ON core.exchange_rates
    (base_currency_code, quote_currency_code, effective_at DESC);

COMMENT ON TABLE core.exchange_rates IS
'Stores sourced exchange-rate observations. A rate expresses units of quote currency per one unit of base currency.';

-- ------------------------------------------------------------
-- 4. MEASUREMENT UNITS
-- ------------------------------------------------------------

CREATE TABLE core.measurement_units (
    unit_id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    unit_code           VARCHAR(30) NOT NULL UNIQUE,
    unit_name           VARCHAR(100) NOT NULL,
    unit_symbol         VARCHAR(20),
    dimension_code      VARCHAR(30) NOT NULL,
    decimal_precision   SMALLINT NOT NULL DEFAULT 3,
    is_active           BOOLEAN NOT NULL DEFAULT TRUE,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT measurement_units_code_nonempty_ck
        CHECK (BTRIM(unit_code) <> ''),

    CONSTRAINT measurement_units_name_nonempty_ck
        CHECK (BTRIM(unit_name) <> ''),

    CONSTRAINT measurement_units_dimension_nonempty_ck
        CHECK (BTRIM(dimension_code) <> ''),

    CONSTRAINT measurement_units_precision_ck
        CHECK (decimal_precision BETWEEN 0 AND 6)
);

COMMENT ON TABLE core.measurement_units IS
'Canonical units for product quantities, purchasing, inventory, sales and logistics.';

-- Initial commonly used units.
INSERT INTO core.measurement_units
    (unit_code, unit_name, unit_symbol, dimension_code, decimal_precision)
VALUES
    ('KG',    'Kilogram',       'kg',    'MASS',   3),
    ('G',     'Gram',           'g',     'MASS',   0),
    ('TONNE', 'Metric tonne',   't',     'MASS',   3),
    ('L',     'Litre',          'L',     'VOLUME', 3),
    ('ML',    'Millilitre',     'ml',    'VOLUME', 0),
    ('EACH',  'Each',           'each',  'COUNT',  0),
    ('BOX',   'Box',            'box',   'COUNT',  0),
    ('BAG',   'Bag',            'bag',   'COUNT',  0),
    ('CRATE', 'Crate',          'crate', 'COUNT',  0)
ON CONFLICT (unit_code) DO NOTHING;

-- ------------------------------------------------------------
-- 5. UNIT CONVERSIONS
-- ------------------------------------------------------------

CREATE TABLE core.unit_conversions (
    unit_conversion_id  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    from_unit_id        UUID NOT NULL,
    to_unit_id          UUID NOT NULL,
    conversion_factor   NUMERIC(24,12) NOT NULL,
    effective_from      DATE NOT NULL,
    effective_to        DATE,
    is_active           BOOLEAN NOT NULL DEFAULT TRUE,
    conversion_note     TEXT,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_by          UUID,

    CONSTRAINT unit_conversions_from_unit_fk
        FOREIGN KEY (from_unit_id)
        REFERENCES core.measurement_units(unit_id)
        ON DELETE RESTRICT,

    CONSTRAINT unit_conversions_to_unit_fk
        FOREIGN KEY (to_unit_id)
        REFERENCES core.measurement_units(unit_id)
        ON DELETE RESTRICT,

    CONSTRAINT unit_conversions_distinct_units_ck
        CHECK (from_unit_id <> to_unit_id),

    CONSTRAINT unit_conversions_positive_factor_ck
        CHECK (conversion_factor > 0),

    CONSTRAINT unit_conversions_valid_dates_ck
        CHECK (effective_to IS NULL OR effective_to >= effective_from),

    CONSTRAINT unit_conversions_unique_start_uq
        UNIQUE (from_unit_id, to_unit_id, effective_from)
);

CREATE INDEX unit_conversions_lookup_idx
    ON core.unit_conversions
    (from_unit_id, to_unit_id, effective_from DESC);

-- Conversion dimensions must match.
CREATE OR REPLACE FUNCTION core.validate_unit_conversion_dimensions()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_from_dimension VARCHAR(30);
    v_to_dimension   VARCHAR(30);
BEGIN
    SELECT dimension_code
      INTO v_from_dimension
      FROM core.measurement_units
     WHERE unit_id = NEW.from_unit_id;

    SELECT dimension_code
      INTO v_to_dimension
      FROM core.measurement_units
     WHERE unit_id = NEW.to_unit_id;

    IF v_from_dimension IS NULL OR v_to_dimension IS NULL THEN
        RAISE EXCEPTION 'Both conversion units must exist';
    END IF;

    IF v_from_dimension <> v_to_dimension THEN
        RAISE EXCEPTION
            'Unit conversion cannot cross dimensions: % to %',
            v_from_dimension, v_to_dimension;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER unit_conversion_dimension_validation_trg
BEFORE INSERT OR UPDATE OF from_unit_id, to_unit_id
ON core.unit_conversions
FOR EACH ROW
EXECUTE FUNCTION core.validate_unit_conversion_dimensions();

-- Initial stable conversions.
INSERT INTO core.unit_conversions
    (from_unit_id, to_unit_id, conversion_factor, effective_from,
     conversion_note)
SELECT
    f.unit_id,
    t.unit_id,
    x.factor,
    DATE '2026-01-01',
    x.note
FROM (
    VALUES
        ('KG', 'G',     1000::NUMERIC, 'One kilogram equals 1,000 grams.'),
        ('TONNE', 'KG', 1000::NUMERIC, 'One metric tonne equals 1,000 kilograms.'),
        ('L', 'ML',     1000::NUMERIC, 'One litre equals 1,000 millilitres.')
) AS x(from_code, to_code, factor, note)
JOIN core.measurement_units f ON f.unit_code = x.from_code
JOIN core.measurement_units t ON t.unit_code = x.to_code
ON CONFLICT (from_unit_id, to_unit_id, effective_from) DO NOTHING;

-- ------------------------------------------------------------
-- 6. GEOGRAPHICAL REFERENCE DATA
-- ------------------------------------------------------------

CREATE TABLE core.countries (
    country_id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    country_code_alpha2 VARCHAR(2) NOT NULL UNIQUE,
    country_code_alpha3 VARCHAR(3) NOT NULL UNIQUE,
    country_name        VARCHAR(120) NOT NULL,
    is_active           BOOLEAN NOT NULL DEFAULT TRUE,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT countries_alpha2_format_ck
        CHECK (country_code_alpha2 ~ '^[A-Z]{2}$'),

    CONSTRAINT countries_alpha3_format_ck
        CHECK (country_code_alpha3 ~ '^[A-Z]{3}$'),

    CONSTRAINT countries_name_nonempty_ck
        CHECK (BTRIM(country_name) <> '')
);

CREATE TABLE core.regions (
    region_id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    country_id          UUID NOT NULL,
    region_code         VARCHAR(30),
    region_name         VARCHAR(120) NOT NULL,
    is_active           BOOLEAN NOT NULL DEFAULT TRUE,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT regions_country_fk
        FOREIGN KEY (country_id)
        REFERENCES core.countries(country_id)
        ON DELETE RESTRICT,

    CONSTRAINT regions_name_nonempty_ck
        CHECK (BTRIM(region_name) <> ''),

    CONSTRAINT regions_country_name_uq
        UNIQUE (country_id, region_name)
);

CREATE UNIQUE INDEX regions_country_code_uq
    ON core.regions(country_id, region_code)
    WHERE region_code IS NOT NULL;

CREATE TABLE core.districts (
    district_id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    region_id           UUID NOT NULL,
    district_code       VARCHAR(30),
    district_name       VARCHAR(120) NOT NULL,
    is_active           BOOLEAN NOT NULL DEFAULT TRUE,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT districts_region_fk
        FOREIGN KEY (region_id)
        REFERENCES core.regions(region_id)
        ON DELETE RESTRICT,

    CONSTRAINT districts_name_nonempty_ck
        CHECK (BTRIM(district_name) <> ''),

    CONSTRAINT districts_region_name_uq
        UNIQUE (region_id, district_name)
);

CREATE UNIQUE INDEX districts_region_code_uq
    ON core.districts(region_id, district_code)
    WHERE district_code IS NOT NULL;

-- Initial operating country. Regional and district data will be
-- loaded from an approved authoritative geographical dataset.
INSERT INTO core.countries
    (country_code_alpha2, country_code_alpha3, country_name)
VALUES
    ('TZ', 'TZA', 'Tanzania')
ON CONFLICT (country_code_alpha2) DO NOTHING;

-- ------------------------------------------------------------
-- 7. TAX CLASSIFICATIONS AND EFFECTIVE-DATED TAX RATES
-- ------------------------------------------------------------

CREATE TABLE core.tax_codes (
    tax_code_id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    tax_code            VARCHAR(40) NOT NULL UNIQUE,
    tax_name            VARCHAR(150) NOT NULL,
    country_id          UUID NOT NULL,
    tax_category        VARCHAR(40) NOT NULL,
    calculation_method  VARCHAR(20) NOT NULL DEFAULT 'EXCLUSIVE',
    description         TEXT,
    is_active           BOOLEAN NOT NULL DEFAULT TRUE,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT tax_codes_country_fk
        FOREIGN KEY (country_id)
        REFERENCES core.countries(country_id)
        ON DELETE RESTRICT,

    CONSTRAINT tax_codes_code_nonempty_ck
        CHECK (BTRIM(tax_code) <> ''),

    CONSTRAINT tax_codes_name_nonempty_ck
        CHECK (BTRIM(tax_name) <> ''),

    CONSTRAINT tax_codes_method_ck
        CHECK (calculation_method IN ('INCLUSIVE', 'EXCLUSIVE', 'NONE'))
);

CREATE TABLE core.tax_rates (
    tax_rate_id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    tax_code_id         UUID NOT NULL,
    rate_value          NUMERIC(12,8) NOT NULL,
    effective_from      DATE NOT NULL,
    effective_to        DATE,
    legal_reference     VARCHAR(255),
    approval_reference  VARCHAR(255),
    is_active           BOOLEAN NOT NULL DEFAULT TRUE,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_by          UUID,

    CONSTRAINT tax_rates_tax_code_fk
        FOREIGN KEY (tax_code_id)
        REFERENCES core.tax_codes(tax_code_id)
        ON DELETE RESTRICT,

    CONSTRAINT tax_rates_nonnegative_ck
        CHECK (rate_value >= 0),

    CONSTRAINT tax_rates_valid_dates_ck
        CHECK (effective_to IS NULL OR effective_to >= effective_from),

    CONSTRAINT tax_rates_unique_start_uq
        UNIQUE (tax_code_id, effective_from)
);

CREATE INDEX tax_rates_effective_lookup_idx
    ON core.tax_rates(tax_code_id, effective_from DESC);

COMMENT ON TABLE core.tax_codes IS
'Tax classification master. Tax applicability and registration status must be configured following verified legal and accounting review.';

COMMENT ON COLUMN core.tax_rates.rate_value IS
'Decimal rate, not a percentage number. For example, 0.18 represents 18%. No default rate is assumed.';

-- Deliberately no tax rate rows are seeded.

-- ------------------------------------------------------------
-- 8. FISCAL YEARS AND FINANCIAL PERIODS
-- ------------------------------------------------------------

CREATE TABLE core.fiscal_years (
    fiscal_year_id      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    fiscal_year_code    VARCHAR(30) NOT NULL UNIQUE,
    fiscal_year_name    VARCHAR(100) NOT NULL,
    start_date          DATE NOT NULL,
    end_date            DATE NOT NULL,
    status              VARCHAR(20) NOT NULL DEFAULT 'DRAFT',
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_by          UUID,

    CONSTRAINT fiscal_years_valid_dates_ck
        CHECK (end_date >= start_date),

    CONSTRAINT fiscal_years_status_ck
        CHECK (status IN ('DRAFT', 'OPEN', 'CLOSED', 'LOCKED')),

    CONSTRAINT fiscal_years_name_nonempty_ck
        CHECK (BTRIM(fiscal_year_name) <> '')
);

CREATE TABLE core.financial_periods (
    financial_period_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    fiscal_year_id      UUID NOT NULL,
    period_number       SMALLINT NOT NULL,
    period_code         VARCHAR(40) NOT NULL UNIQUE,
    period_name         VARCHAR(100) NOT NULL,
    start_date          DATE NOT NULL,
    end_date            DATE NOT NULL,
    status              VARCHAR(20) NOT NULL DEFAULT 'FUTURE',
    closed_at           TIMESTAMPTZ,
    closed_by           UUID,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT financial_periods_fiscal_year_fk
        FOREIGN KEY (fiscal_year_id)
        REFERENCES core.fiscal_years(fiscal_year_id)
        ON DELETE RESTRICT,

    CONSTRAINT financial_periods_number_ck
        CHECK (period_number > 0),

    CONSTRAINT financial_periods_valid_dates_ck
        CHECK (end_date >= start_date),

    CONSTRAINT financial_periods_status_ck
        CHECK (status IN ('FUTURE', 'OPEN', 'CLOSED', 'LOCKED')),

    CONSTRAINT financial_periods_year_number_uq
        UNIQUE (fiscal_year_id, period_number)
);

CREATE INDEX financial_periods_date_lookup_idx
    ON core.financial_periods(start_date, end_date);

COMMENT ON TABLE core.fiscal_years IS
'Company-approved financial year definitions. No fiscal year is assumed or automatically opened.';

COMMENT ON TABLE core.financial_periods IS
'Financial posting periods. Period overlap and year-boundary validation must be enforced by the controlled setup workflow before opening periods.';

-- ------------------------------------------------------------
-- 9. CONTROLLED SYSTEM NUMBERING SEQUENCES
-- ------------------------------------------------------------

CREATE TABLE core.system_sequences (
    system_sequence_id  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    sequence_key        VARCHAR(80) NOT NULL UNIQUE,
    sequence_name       VARCHAR(150) NOT NULL,
    prefix              VARCHAR(30) NOT NULL DEFAULT '',
    next_value          BIGINT NOT NULL DEFAULT 1,
    minimum_digits      SMALLINT NOT NULL DEFAULT 6,
    reset_policy        VARCHAR(20) NOT NULL DEFAULT 'NEVER',
    last_reset_at       TIMESTAMPTZ,
    is_active           BOOLEAN NOT NULL DEFAULT TRUE,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT system_sequences_key_nonempty_ck
        CHECK (BTRIM(sequence_key) <> ''),

    CONSTRAINT system_sequences_name_nonempty_ck
        CHECK (BTRIM(sequence_name) <> ''),

    CONSTRAINT system_sequences_next_value_ck
        CHECK (next_value > 0),

    CONSTRAINT system_sequences_digits_ck
        CHECK (minimum_digits BETWEEN 1 AND 18),

    CONSTRAINT system_sequences_reset_policy_ck
        CHECK (reset_policy IN ('NEVER', 'YEARLY', 'MONTHLY'))
);

COMMENT ON TABLE core.system_sequences IS
'Configuration for business document numbering. Number allocation must use a controlled, atomic server-side function in a later migration.';

-- No document sequence is seeded until numbering formats are approved.

-- ------------------------------------------------------------
-- 10. MIGRATION REGISTRY
-- ------------------------------------------------------------

CREATE TABLE platform.schema_migration_registry (
    migration_version    VARCHAR(30) PRIMARY KEY,
    migration_name       VARCHAR(200) NOT NULL,
    checksum_sha256      CHAR(64) NOT NULL,
    applied_at           TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    applied_by           VARCHAR(150) NOT NULL,
    execution_duration_ms BIGINT,
    notes                TEXT,

    CONSTRAINT migration_version_nonempty_ck
        CHECK (BTRIM(migration_version) <> ''),

    CONSTRAINT migration_name_nonempty_ck
        CHECK (BTRIM(migration_name) <> ''),

    CONSTRAINT migration_checksum_format_ck
        CHECK (checksum_sha256 ~ '^[a-fA-F0-9]{64}$'),

    CONSTRAINT migration_duration_nonnegative_ck
        CHECK (
            execution_duration_ms IS NULL
            OR execution_duration_ms >= 0
        )
);

COMMENT ON TABLE platform.schema_migration_registry IS
'Application-level migration audit registry. The deployment migration runner remains the authoritative execution mechanism; this table does not replace its own migration history.';

-- ------------------------------------------------------------
-- 11. FINAL NOTES
-- ------------------------------------------------------------

-- Intentionally not created here:
-- - Authentication users or profiles.
-- - Organisation and employee records.
-- - Default fiscal years or financial periods.
-- - Tax rates or assumed tax registration.
-- - FX rates without a trusted source.
-- - Business document numbering formats.
--
-- These require later domain migrations or formally approved
-- company configuration.

-- ============================================================
-- END OF MIGRATION 0001
-- ============================================================