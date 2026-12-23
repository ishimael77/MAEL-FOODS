
-- ============================================================
-- MAEL FOODS
-- Migration: 0004_products_and_specifications.sql
-- Document: MAEL-DB-MIG-0004
-- Purpose: Product catalogue and agricultural specifications.
-- Platform: Supabase PostgreSQL
-- Status: Proposed; not yet executed.
-- Dependencies:
--   0001_enterprise_foundation.sql
--   0002_identity_and_access.sql
--   0003_organisations_and_memberships.sql
-- ============================================================
-- ------------------------------------------------------------
-- 1. PRODUCT CATEGORIES
-- Hierarchical product classification.
-- ------------------------------------------------------------

CREATE TABLE catalog.product_categories (
    product_category_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    parent_category_id  UUID,
    category_code       VARCHAR(60) NOT NULL UNIQUE,
    category_name       VARCHAR(150) NOT NULL,
    category_description TEXT,
    display_order       INTEGER NOT NULL DEFAULT 0,
    is_active           BOOLEAN NOT NULL DEFAULT TRUE,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_by          UUID,

    CONSTRAINT product_categories_parent_fk
        FOREIGN KEY (parent_category_id)
        REFERENCES catalog.product_categories(product_category_id)
        ON DELETE RESTRICT,

    CONSTRAINT product_categories_created_by_fk
        FOREIGN KEY (created_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT product_categories_code_nonempty_ck
        CHECK (BTRIM(category_code) <> ''),

    CONSTRAINT product_categories_name_nonempty_ck
        CHECK (BTRIM(category_name) <> ''),

    CONSTRAINT product_categories_not_own_parent_ck
        CHECK (
            parent_category_id IS NULL
            OR parent_category_id <> product_category_id
        )
);

CREATE INDEX product_categories_parent_idx
    ON catalog.product_categories(parent_category_id);

-- Prevent category hierarchy cycles.
CREATE OR REPLACE FUNCTION catalog.prevent_category_cycle()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_cycle_found BOOLEAN;
BEGIN
    IF NEW.parent_category_id IS NULL THEN
        RETURN NEW;
    END IF;

    IF NEW.product_category_id IS NULL THEN
        -- New row: parent cannot be a descendant of a new row.
        RETURN NEW;
    END IF;

    WITH RECURSIVE ancestors AS (
        SELECT
            product_category_id,
            parent_category_id
        FROM catalog.product_categories
        WHERE product_category_id = NEW.parent_category_id

        UNION ALL

        SELECT
            c.product_category_id,
            c.parent_category_id
        FROM catalog.product_categories c
        JOIN ancestors a
          ON c.product_category_id = a.parent_category_id
    )
    SELECT EXISTS (
        SELECT 1
        FROM ancestors
        WHERE product_category_id = NEW.product_category_id
    )
    INTO v_cycle_found;

    IF v_cycle_found THEN
        RAISE EXCEPTION 'Product category hierarchy cycle detected';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER product_categories_cycle_trg
BEFORE INSERT OR UPDATE OF parent_category_id
ON catalog.product_categories
FOR EACH ROW
EXECUTE FUNCTION catalog.prevent_category_cycle();

-- ------------------------------------------------------------
-- 2. PRODUCTS
-- Canonical product identity.
-- ------------------------------------------------------------

CREATE TABLE catalog.products (
    product_id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    product_category_id UUID NOT NULL,

    product_code        VARCHAR(80) NOT NULL UNIQUE,
    product_name        VARCHAR(180) NOT NULL,
    product_description TEXT,

    product_type        VARCHAR(30) NOT NULL DEFAULT 'PHYSICAL',
    default_unit_id     UUID NOT NULL,

    is_perishable       BOOLEAN NOT NULL DEFAULT FALSE,
    requires_expiry     BOOLEAN NOT NULL DEFAULT FALSE,
    requires_lot_tracking BOOLEAN NOT NULL DEFAULT TRUE,
    requires_quality_inspection BOOLEAN NOT NULL DEFAULT FALSE,

    product_status      VARCHAR(25) NOT NULL DEFAULT 'DRAFT',

    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_by          UUID,
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_by          UUID,

    CONSTRAINT products_category_fk
        FOREIGN KEY (product_category_id)
        REFERENCES catalog.product_categories(product_category_id)
        ON DELETE RESTRICT,

    CONSTRAINT products_default_unit_fk
        FOREIGN KEY (default_unit_id)
        REFERENCES core.measurement_units(unit_id)
        ON DELETE RESTRICT,

    CONSTRAINT products_created_by_fk
        FOREIGN KEY (created_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT products_updated_by_fk
        FOREIGN KEY (updated_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT products_code_nonempty_ck
        CHECK (BTRIM(product_code) <> ''),

    CONSTRAINT products_name_nonempty_ck
        CHECK (BTRIM(product_name) <> ''),

    CONSTRAINT products_type_ck
        CHECK (
            product_type IN (
                'PHYSICAL',
                'SERVICE',
                'OTHER'
            )
        ),

    CONSTRAINT products_status_ck
        CHECK (
            product_status IN (
                'DRAFT',
                'ACTIVE',
                'INACTIVE',
                'DISCONTINUED',
                'ARCHIVED'
            )
        ),

    CONSTRAINT products_expiry_requires_perishable_ck
        CHECK (
            requires_expiry = FALSE
            OR is_perishable = TRUE
        )
);

CREATE INDEX products_category_idx
    ON catalog.products(product_category_id);

CREATE INDEX products_status_idx
    ON catalog.products(product_status);

CREATE INDEX products_name_search_idx
    ON catalog.products(LOWER(product_name));

COMMENT ON TABLE catalog.products IS
'Canonical catalogue of goods and services traded by MAEL FOODS. Product identity is separate from packaging and supplier-specific offers.';

-- ------------------------------------------------------------
-- 3. PRODUCT VARIANTS
-- Commercially distinguishable forms of a product.
-- ------------------------------------------------------------

CREATE TABLE catalog.product_variants (
    product_variant_id  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    product_id          UUID NOT NULL,

    variant_code        VARCHAR(100) NOT NULL UNIQUE,
    variant_name        VARCHAR(180) NOT NULL,
    variant_description TEXT,

    packaging_quantity  NUMERIC(20,6),
    packaging_unit_id   UUID,

    barcode             VARCHAR(100),
    is_default          BOOLEAN NOT NULL DEFAULT FALSE,
    variant_status      VARCHAR(25) NOT NULL DEFAULT 'ACTIVE',

    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_by          UUID,
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_by          UUID,

    CONSTRAINT product_variants_product_fk
        FOREIGN KEY (product_id)
        REFERENCES catalog.products(product_id)
        ON DELETE RESTRICT,

    CONSTRAINT product_variants_packaging_unit_fk
        FOREIGN KEY (packaging_unit_id)
        REFERENCES core.measurement_units(unit_id)
        ON DELETE RESTRICT,

    CONSTRAINT product_variants_created_by_fk
        FOREIGN KEY (created_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT product_variants_updated_by_fk
        FOREIGN KEY (updated_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT product_variants_code_nonempty_ck
        CHECK (BTRIM(variant_code) <> ''),

    CONSTRAINT product_variants_name_nonempty_ck
        CHECK (BTRIM(variant_name) <> ''),

    CONSTRAINT product_variants_packaging_ck
        CHECK (
            (
                packaging_quantity IS NULL
                AND packaging_unit_id IS NULL
            )
            OR
            (
                packaging_quantity > 0
                AND packaging_unit_id IS NOT NULL
            )
        ),

    CONSTRAINT product_variants_status_ck
        CHECK (
            variant_status IN (
                'ACTIVE',
                'INACTIVE',
                'DISCONTINUED',
                'ARCHIVED'
            )
        )
);

CREATE INDEX product_variants_product_idx
    ON catalog.product_variants(product_id);

CREATE UNIQUE INDEX product_variants_one_default_uq
    ON catalog.product_variants(product_id)
    WHERE is_default = TRUE
      AND variant_status = 'ACTIVE';

CREATE UNIQUE INDEX product_variants_barcode_uq
    ON catalog.product_variants(barcode)
    WHERE barcode IS NOT NULL;

COMMENT ON TABLE catalog.product_variants IS
'Commercial product variants such as packaging size, grade or distinguishable form.';

-- ------------------------------------------------------------
-- 4. SPECIFICATION DEFINITIONS
--
-- Specifications can be defined for a category or an
-- individual product.
--
-- Examples:
--   Rice: variety, moisture, grade, broken percentage.
--   Tomatoes: grade, size, ripeness.
--   Beef: cut, grade, chilled/frozen condition.
-- ------------------------------------------------------------

CREATE TABLE catalog.product_specification_definitions (
    specification_definition_id UUID PRIMARY KEY
        DEFAULT gen_random_uuid(),

    specification_code   VARCHAR(100) NOT NULL UNIQUE,
    specification_name   VARCHAR(150) NOT NULL,
    specification_description TEXT,

    scope_type           VARCHAR(20) NOT NULL,
    product_category_id  UUID,
    product_id           UUID,

    applies_to           VARCHAR(20) NOT NULL DEFAULT 'PRODUCT',

    data_type            VARCHAR(20) NOT NULL,
    unit_id              UUID,

    is_required          BOOLEAN NOT NULL DEFAULT FALSE,
    is_filterable        BOOLEAN NOT NULL DEFAULT FALSE,
    is_active            BOOLEAN NOT NULL DEFAULT TRUE,

    allowed_values       JSONB,

    display_order        INTEGER NOT NULL DEFAULT 0,

    created_at           TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_by           UUID,

    CONSTRAINT product_spec_definitions_category_fk
        FOREIGN KEY (product_category_id)
        REFERENCES catalog.product_categories(product_category_id)
        ON DELETE RESTRICT,

    CONSTRAINT product_spec_definitions_product_fk
        FOREIGN KEY (product_id)
        REFERENCES catalog.products(product_id)
        ON DELETE RESTRICT,

    CONSTRAINT product_spec_definitions_unit_fk
        FOREIGN KEY (unit_id)
        REFERENCES core.measurement_units(unit_id)
        ON DELETE RESTRICT,

    CONSTRAINT product_spec_definitions_created_by_fk
        FOREIGN KEY (created_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT product_spec_definitions_scope_ck
        CHECK (
            (
                scope_type = 'CATEGORY'
                AND product_category_id IS NOT NULL
                AND product_id IS NULL
            )
            OR
            (
                scope_type = 'PRODUCT'
                AND product_id IS NOT NULL
                AND product_category_id IS NULL
            )
        ),

    CONSTRAINT product_spec_definitions_applies_to_ck
        CHECK (applies_to IN ('PRODUCT', 'VARIANT', 'BOTH')),

    CONSTRAINT product_spec_definitions_data_type_ck
        CHECK (
            data_type IN (
                'TEXT',
                'NUMERIC',
                'BOOLEAN',
                'DATE',
                'JSON'
            )
        ),

    CONSTRAINT product_spec_definitions_unit_ck
        CHECK (
            unit_id IS NULL
            OR data_type = 'NUMERIC'
        ),

    CONSTRAINT product_spec_definitions_allowed_values_ck
        CHECK (
            allowed_values IS NULL
            OR jsonb_typeof(allowed_values) = 'array'
        )
);

CREATE INDEX product_spec_definitions_category_idx
    ON catalog.product_specification_definitions(product_category_id)
    WHERE product_category_id IS NOT NULL;

CREATE INDEX product_spec_definitions_product_idx
    ON catalog.product_specification_definitions(product_id)
    WHERE product_id IS NOT NULL;

-- ------------------------------------------------------------
-- 5. PRODUCT SPECIFICATION VALUES
--
-- Exactly one value column must be populated.
-- A value belongs either to a product or a variant.
-- ------------------------------------------------------------

CREATE TABLE catalog.product_specification_values (
    product_specification_value_id UUID PRIMARY KEY
        DEFAULT gen_random_uuid(),

    specification_definition_id UUID NOT NULL,

    product_id          UUID,
    product_variant_id  UUID,

    text_value          TEXT,
    numeric_value       NUMERIC(20,6),
    boolean_value       BOOLEAN,
    date_value          DATE,
    json_value          JSONB,

    recorded_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    recorded_by         UUID,

    updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_by          UUID,

    CONSTRAINT product_spec_values_definition_fk
        FOREIGN KEY (specification_definition_id)
        REFERENCES catalog.product_specification_definitions(
            specification_definition_id
        )
        ON DELETE RESTRICT,

    CONSTRAINT product_spec_values_product_fk
        FOREIGN KEY (product_id)
        REFERENCES catalog.products(product_id)
        ON DELETE RESTRICT,

    CONSTRAINT product_spec_values_variant_fk
        FOREIGN KEY (product_variant_id)
        REFERENCES catalog.product_variants(product_variant_id)
        ON DELETE RESTRICT,

    CONSTRAINT product_spec_values_recorded_by_fk
        FOREIGN KEY (recorded_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT product_spec_values_updated_by_fk
        FOREIGN KEY (updated_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT product_spec_values_one_owner_ck
        CHECK (
            (product_id IS NOT NULL AND product_variant_id IS NULL)
            OR
            (product_id IS NULL AND product_variant_id IS NOT NULL)
        ),

    CONSTRAINT product_spec_values_one_value_ck
        CHECK (
            num_nonnulls(
                text_value,
                numeric_value,
                boolean_value,
                date_value,
                json_value
            ) = 1
        )
);

CREATE UNIQUE INDEX product_spec_values_product_uq
    ON catalog.product_specification_values(
        product_id,
        specification_definition_id
    )
    WHERE product_id IS NOT NULL;

CREATE UNIQUE INDEX product_spec_values_variant_uq
    ON catalog.product_specification_values(
        product_variant_id,
        specification_definition_id
    )
    WHERE product_variant_id IS NOT NULL;

CREATE INDEX product_spec_values_definition_idx
    ON catalog.product_specification_values(
        specification_definition_id
    );

-- Validate value type and product/variant applicability.
CREATE OR REPLACE FUNCTION catalog.validate_product_specification_value()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_data_type       VARCHAR(20);
    v_scope_type      VARCHAR(20);
    v_applies_to      VARCHAR(20);
    v_definition_product UUID;
    v_definition_category UUID;
    v_owner_product   UUID;
    v_owner_category  UUID;
    v_allowed_values  JSONB;
    v_actual_value    JSONB;
BEGIN
    SELECT
        data_type,
        scope_type,
        applies_to,
        product_id,
        product_category_id,
        allowed_values
    INTO
        v_data_type,
        v_scope_type,
        v_applies_to,
        v_definition_product,
        v_definition_category,
        v_allowed_values
    FROM catalog.product_specification_definitions
    WHERE specification_definition_id =
          NEW.specification_definition_id
      AND is_active = TRUE;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Specification definition does not exist or is inactive';
    END IF;

    IF NEW.product_id IS NOT NULL THEN
        v_owner_product := NEW.product_id;

        SELECT product_category_id
          INTO v_owner_category
          FROM catalog.products
         WHERE product_id = NEW.product_id;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Product does not exist';
        END IF;

        IF v_applies_to NOT IN ('PRODUCT', 'BOTH') THEN
            RAISE EXCEPTION
                'Specification definition does not apply to products';
        END IF;

    ELSE
        SELECT product_id
          INTO v_owner_product
          FROM catalog.product_variants
         WHERE product_variant_id = NEW.product_variant_id;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Product variant does not exist';
        END IF;

        SELECT product_category_id
          INTO v_owner_category
          FROM catalog.products
         WHERE product_id = v_owner_product;

        IF v_applies_to NOT IN ('VARIANT', 'BOTH') THEN
            RAISE EXCEPTION
                'Specification definition does not apply to variants';
        END IF;
    END IF;

    IF v_scope_type = 'PRODUCT'
       AND v_definition_product <> v_owner_product THEN
        RAISE EXCEPTION
            'Product-specific specification belongs to another product';
    END IF;

    IF v_scope_type = 'CATEGORY'
       AND v_definition_category <> v_owner_category THEN
        RAISE EXCEPTION
            'Specification category does not match product category';
    END IF;

    -- Enforce the typed value column.
    IF v_data_type = 'TEXT' AND NEW.text_value IS NULL THEN
        RAISE EXCEPTION 'TEXT specification requires text_value';
    ELSIF v_data_type = 'NUMERIC' AND NEW.numeric_value IS NULL THEN
        RAISE EXCEPTION 'NUMERIC specification requires numeric_value';
    ELSIF v_data_type = 'BOOLEAN' AND NEW.boolean_value IS NULL THEN
        RAISE EXCEPTION 'BOOLEAN specification requires boolean_value';
    ELSIF v_data_type = 'DATE' AND NEW.date_value IS NULL THEN
        RAISE EXCEPTION 'DATE specification requires date_value';
    ELSIF v_data_type = 'JSON' AND NEW.json_value IS NULL THEN
        RAISE EXCEPTION 'JSON specification requires json_value';
    END IF;

    IF v_allowed_values IS NOT NULL THEN
        CASE v_data_type
            WHEN 'TEXT' THEN
                v_actual_value := to_jsonb(NEW.text_value);
            WHEN 'NUMERIC' THEN
                v_actual_value := to_jsonb(NEW.numeric_value);
            WHEN 'BOOLEAN' THEN
                v_actual_value := to_jsonb(NEW.boolean_value);
            WHEN 'DATE' THEN
                v_actual_value := to_jsonb(NEW.date_value::TEXT);
            WHEN 'JSON' THEN
                v_actual_value := NEW.json_value;
        END CASE;

        IF NOT (v_allowed_values @> jsonb_build_array(v_actual_value)) THEN
            RAISE EXCEPTION
                'Specification value is not in the permitted values list';
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER product_specification_value_validation_trg
BEFORE INSERT OR UPDATE
ON catalog.product_specification_values
FOR EACH ROW
EXECUTE FUNCTION catalog.validate_product_specification_value();

-- ------------------------------------------------------------
-- 6. SUPPLIER PRODUCT CAPABILITIES
--
-- Links a supplier organisation to a product or variant.
-- Organisation must have an active SUPPLIER role.
-- ------------------------------------------------------------

CREATE TABLE catalog.supplier_products (
    supplier_product_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    supplier_organisation_id UUID NOT NULL,
    product_id          UUID NOT NULL,
    product_variant_id  UUID,

    supplier_product_code VARCHAR(100),
    supplier_product_name VARCHAR(180),

    minimum_order_quantity NUMERIC(20,6),
    minimum_order_unit_id UUID,

    typical_lead_time_days INTEGER,

    capability_status   VARCHAR(25) NOT NULL DEFAULT 'PENDING',
    quality_status      VARCHAR(25) NOT NULL DEFAULT 'NOT_ASSESSED',

    effective_from      DATE NOT NULL DEFAULT CURRENT_DATE,
    effective_to        DATE,

    verified_at         TIMESTAMPTZ,
    verified_by         UUID,

    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_by          UUID,
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_by          UUID,

    CONSTRAINT supplier_products_organisation_fk
        FOREIGN KEY (supplier_organisation_id)
        REFERENCES org.organisations(organisation_id)
        ON DELETE RESTRICT,

    CONSTRAINT supplier_products_product_fk
        FOREIGN KEY (product_id)
        REFERENCES catalog.products(product_id)
        ON DELETE RESTRICT,

    CONSTRAINT supplier_products_variant_fk
        FOREIGN KEY (product_variant_id)
        REFERENCES catalog.product_variants(product_variant_id)
        ON DELETE RESTRICT,

    CONSTRAINT supplier_products_minimum_unit_fk
        FOREIGN KEY (minimum_order_unit_id)
        REFERENCES core.measurement_units(unit_id)
        ON DELETE RESTRICT,

    CONSTRAINT supplier_products_verified_by_fk
        FOREIGN KEY (verified_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT supplier_products_created_by_fk
        FOREIGN KEY (created_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT supplier_products_updated_by_fk
        FOREIGN KEY (updated_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT supplier_products_variant_pair_ck
        CHECK (
            product_variant_id IS NOT NULL
            OR product_id IS NOT NULL
        ),

    CONSTRAINT supplier_products_minimum_order_ck
        CHECK (
            (
                minimum_order_quantity IS NULL
                AND minimum_order_unit_id IS NULL
            )
            OR
            (
                minimum_order_quantity > 0
                AND minimum_order_unit_id IS NOT NULL
            )
        ),

    CONSTRAINT supplier_products_lead_time_ck
        CHECK (
            typical_lead_time_days IS NULL
            OR typical_lead_time_days >= 0
        ),

    CONSTRAINT supplier_products_status_ck
        CHECK (
            capability_status IN (
                'PENDING',
                'ACTIVE',
                'SUSPENDED',
                'REJECTED',
                'INACTIVE'
            )
        ),

    CONSTRAINT supplier_products_quality_ck
        CHECK (
            quality_status IN (
                'NOT_ASSESSED',
                'PENDING',
                'APPROVED',
                'CONDITIONAL',
                'REJECTED'
            )
        ),

    CONSTRAINT supplier_products_valid_dates_ck
        CHECK (
            effective_to IS NULL
            OR effective_to >= effective_from
        ),

    CONSTRAINT supplier_products_verification_pair_ck
        CHECK (
            (verified_at IS NULL AND verified_by IS NULL)
            OR
            (verified_at IS NOT NULL AND verified_by IS NOT NULL)
        )
);

CREATE INDEX supplier_products_supplier_idx
    ON catalog.supplier_products(supplier_organisation_id);

CREATE INDEX supplier_products_product_idx
    ON catalog.supplier_products(product_id);

CREATE INDEX supplier_products_variant_idx
    ON catalog.supplier_products(product_variant_id)
    WHERE product_variant_id IS NOT NULL;

CREATE UNIQUE INDEX supplier_products_base_uq
    ON catalog.supplier_products(
        supplier_organisation_id,
        product_id
    )
    WHERE product_variant_id IS NULL;

CREATE UNIQUE INDEX supplier_products_variant_uq
    ON catalog.supplier_products(
        supplier_organisation_id,
        product_variant_id
    )
    WHERE product_variant_id IS NOT NULL;

-- Validate active supplier role and product/variant relationship.
CREATE OR REPLACE FUNCTION catalog.validate_supplier_product()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_role_exists BOOLEAN;
    v_variant_product UUID;
BEGIN
    SELECT EXISTS (
        SELECT 1
        FROM org.organisation_roles r
        WHERE r.organisation_id = NEW.supplier_organisation_id
          AND r.role_code = 'SUPPLIER'
          AND r.role_status = 'ACTIVE'
          AND r.effective_from <= CURRENT_DATE
          AND (
              r.effective_to IS NULL
              OR r.effective_to >= CURRENT_DATE
          )
    )
    INTO v_role_exists;

    IF NOT v_role_exists THEN
        RAISE EXCEPTION
            'Organisation does not have an active SUPPLIER role';
    END IF;

    IF NEW.product_variant_id IS NOT NULL THEN
        SELECT product_id
          INTO v_variant_product
          FROM catalog.product_variants
         WHERE product_variant_id = NEW.product_variant_id;

        IF v_variant_product IS NULL THEN
            RAISE EXCEPTION 'Product variant does not exist';
        END IF;

        IF v_variant_product <> NEW.product_id THEN
            RAISE EXCEPTION
                'Supplier product variant does not belong to product';
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER supplier_product_validation_trg
BEFORE INSERT OR UPDATE
ON catalog.supplier_products
FOR EACH ROW
EXECUTE FUNCTION catalog.validate_supplier_product();

COMMENT ON TABLE catalog.supplier_products IS
'Records supplier capability and product availability relationships. It does not represent stock owned by MAEL FOODS.';

-- ------------------------------------------------------------
-- 7. PRODUCT PRICE HISTORY
--
-- Supports:
--   SUPPLIER_COST
--   REFERENCE_MARKET
--   INTERNAL_BASE
--
-- This is historical price information, not a replacement
-- for approved purchase orders or customer quotations.
-- ------------------------------------------------------------

CREATE TABLE catalog.product_price_history (
    product_price_history_id UUID PRIMARY KEY
        DEFAULT gen_random_uuid(),

    product_id          UUID NOT NULL,
    product_variant_id  UUID,

    supplier_organisation_id UUID,

    price_type          VARCHAR(30) NOT NULL,
    price_amount        NUMERIC(20,4) NOT NULL,
    currency_code       VARCHAR(3) NOT NULL,
    unit_id             UUID NOT NULL,

    effective_from      TIMESTAMPTZ NOT NULL,
    effective_to        TIMESTAMPTZ,

    price_source        VARCHAR(30) NOT NULL,
    source_reference    VARCHAR(180),

    approval_status     VARCHAR(20) NOT NULL DEFAULT 'PENDING',

    recorded_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    recorded_by         UUID,

    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT product_price_history_product_fk
        FOREIGN KEY (product_id)
        REFERENCES catalog.products(product_id)
        ON DELETE RESTRICT,

    CONSTRAINT product_price_history_variant_fk
        FOREIGN KEY (product_variant_id)
        REFERENCES catalog.product_variants(product_variant_id)
        ON DELETE RESTRICT,

    CONSTRAINT product_price_history_supplier_fk
        FOREIGN KEY (supplier_organisation_id)
        REFERENCES org.organisations(organisation_id)
        ON DELETE RESTRICT,

    CONSTRAINT product_price_history_currency_fk
        FOREIGN KEY (currency_code)
        REFERENCES core.currencies(currency_code)
        ON DELETE RESTRICT,

    CONSTRAINT product_price_history_unit_fk
        FOREIGN KEY (unit_id)
        REFERENCES core.measurement_units(unit_id)
        ON DELETE RESTRICT,

    CONSTRAINT product_price_history_recorded_by_fk
        FOREIGN KEY (recorded_by)
        REFERENCES identity.profiles(user_id)
        ON DELETE RESTRICT,

    CONSTRAINT product_price_history_amount_ck
        CHECK (price_amount >= 0),

    CONSTRAINT product_price_history_type_ck
        CHECK (
            price_type IN (
                'SUPPLIER_COST',
                'REFERENCE_MARKET',
                'INTERNAL_BASE'
            )
        ),

    CONSTRAINT product_price_history_source_ck
        CHECK (
            price_source IN (
                'SUPPLIER_SUBMISSION',
                'MARKET_OBSERVATION',
                'INTERNAL_APPROVAL',
                'IMPORT',
                'OTHER'
            )
        ),

    CONSTRAINT product_price_history_status_ck
        CHECK (
            approval_status IN (
                'PENDING',
                'APPROVED',
                'REJECTED',
                'SUPERSEDED'
            )
        ),

    CONSTRAINT product_price_history_valid_dates_ck
        CHECK (
            effective_to IS NULL
            OR effective_to >= effective_from
        ),

    CONSTRAINT product_price_history_supplier_type_ck
        CHECK (
            (
                price_type = 'SUPPLIER_COST'
                AND supplier_organisation_id IS NOT NULL
            )
            OR
            (
                price_type <> 'SUPPLIER_COST'
                AND supplier_organisation_id IS NULL
            )
        )
);

CREATE INDEX product_price_history_product_idx
    ON catalog.product_price_history(
        product_id,
        effective_from DESC
    );

CREATE INDEX product_price_history_supplier_idx
    ON catalog.product_price_history(
        supplier_organisation_id,
        product_id,
        effective_from DESC
    )
    WHERE supplier_organisation_id IS NOT NULL;

CREATE INDEX product_price_history_variant_idx
    ON catalog.product_price_history(
        product_variant_id,
        effective_from DESC
    )
    WHERE product_variant_id IS NOT NULL;

-- Validate supplier role and product variant.
CREATE OR REPLACE FUNCTION catalog.validate_product_price_history()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_variant_product UUID;
    v_supplier_exists BOOLEAN;
BEGIN
    IF NEW.product_variant_id IS NOT NULL THEN
        SELECT product_id
          INTO v_variant_product
          FROM catalog.product_variants
         WHERE product_variant_id = NEW.product_variant_id;

        IF v_variant_product IS NULL
           OR v_variant_product <> NEW.product_id THEN
            RAISE EXCEPTION
                'Price history variant does not belong to specified product';
        END IF;
    END IF;

    IF NEW.supplier_organisation_id IS NOT NULL THEN
        SELECT EXISTS (
            SELECT 1
            FROM org.organisation_roles r
            WHERE r.organisation_id = NEW.supplier_organisation_id
              AND r.role_code = 'SUPPLIER'
              AND r.role_status = 'ACTIVE'
              AND r.effective_from <= CURRENT_DATE
              AND (
                  r.effective_to IS NULL
                  OR r.effective_to >= CURRENT_DATE
              )
        )
        INTO v_supplier_exists;

        IF NOT v_supplier_exists THEN
            RAISE EXCEPTION
                'Price supplier must have an active SUPPLIER role';
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER product_price_history_validation_trg
BEFORE INSERT OR UPDATE
ON catalog.product_price_history
FOR EACH ROW
EXECUTE FUNCTION catalog.validate_product_price_history();

COMMENT ON TABLE catalog.product_price_history IS
'Historical supplier cost and market/reference pricing. Commercial transactions must use their own approved price snapshots.';

-- ------------------------------------------------------------
-- 8. UPDATED-AT TRIGGERS
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION catalog.set_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at := NOW();
    RETURN NEW;
END;
$$;

CREATE TRIGGER products_set_updated_at_trg
BEFORE UPDATE ON catalog.products
FOR EACH ROW
EXECUTE FUNCTION catalog.set_updated_at();

CREATE TRIGGER product_variants_set_updated_at_trg
BEFORE UPDATE ON catalog.product_variants
FOR EACH ROW
EXECUTE FUNCTION catalog.set_updated_at();

CREATE TRIGGER supplier_products_set_updated_at_trg
BEFORE UPDATE ON catalog.supplier_products
FOR EACH ROW
EXECUTE FUNCTION catalog.set_updated_at();

CREATE TRIGGER product_specification_values_set_updated_at_trg
BEFORE UPDATE ON catalog.product_specification_values
FOR EACH ROW
EXECUTE FUNCTION catalog.set_updated_at();

-- ------------------------------------------------------------
-- 9. ROW LEVEL SECURITY
-- RLS is enabled now. Detailed policies and grants must be
-- implemented and tested before client access is granted.
-- ------------------------------------------------------------

ALTER TABLE catalog.product_categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE catalog.products ENABLE ROW LEVEL SECURITY;
ALTER TABLE catalog.product_variants ENABLE ROW LEVEL SECURITY;
ALTER TABLE catalog.product_specification_definitions ENABLE ROW LEVEL SECURITY;
ALTER TABLE catalog.product_specification_values ENABLE ROW LEVEL SECURITY;
ALTER TABLE catalog.supplier_products ENABLE ROW LEVEL SECURITY;
ALTER TABLE catalog.product_price_history ENABLE ROW LEVEL SECURITY;
-- ============================================================
-- END OF MIGRATION 0004
-- ============================================================
-- NULL-safe packaging constraints, serialised category cycle prevention,
-- and row-locked specification validation are included in the applied migration.
ALTER TABLE catalog.product_variants DROP CONSTRAINT product_variants_packaging_ck,
 ADD CONSTRAINT product_variants_packaging_ck CHECK ((packaging_quantity IS NULL AND packaging_unit_id IS NULL) OR (packaging_quantity IS NOT NULL AND packaging_quantity > 0 AND packaging_unit_id IS NOT NULL));
ALTER TABLE catalog.supplier_products DROP CONSTRAINT supplier_products_minimum_order_ck,
 ADD CONSTRAINT supplier_products_minimum_order_ck CHECK ((minimum_order_quantity IS NULL AND minimum_order_unit_id IS NULL) OR (minimum_order_quantity IS NOT NULL AND minimum_order_quantity > 0 AND minimum_order_unit_id IS NOT NULL));
CREATE OR REPLACE FUNCTION catalog.prevent_category_cycle() RETURNS TRIGGER LANGUAGE plpgsql AS $$ DECLARE v_cycle_found BOOLEAN; BEGIN PERFORM pg_advisory_xact_lock(741205,4); IF NEW.parent_category_id IS NULL OR NEW.product_category_id IS NULL THEN RETURN NEW; END IF; WITH RECURSIVE ancestors(product_category_id,parent_category_id) AS (SELECT c.product_category_id,c.parent_category_id FROM catalog.product_categories c WHERE c.product_category_id=NEW.parent_category_id UNION SELECT c.product_category_id,c.parent_category_id FROM catalog.product_categories c JOIN ancestors a ON c.product_category_id=a.parent_category_id) SELECT EXISTS(SELECT 1 FROM ancestors WHERE product_category_id=NEW.product_category_id) INTO v_cycle_found; IF v_cycle_found THEN RAISE EXCEPTION 'Product category hierarchy cycle detected'; END IF; RETURN NEW; END; $$;
CREATE OR REPLACE FUNCTION catalog.validate_product_specification_value() RETURNS TRIGGER LANGUAGE plpgsql AS $$ DECLARE v_data_type VARCHAR(20); v_scope_type VARCHAR(20); v_applies_to VARCHAR(20); v_definition_product UUID; v_definition_category UUID; v_owner_product UUID; v_owner_category UUID; v_allowed_values JSONB; v_actual_value JSONB; BEGIN SELECT data_type,scope_type,applies_to,product_id,product_category_id,allowed_values INTO v_data_type,v_scope_type,v_applies_to,v_definition_product,v_definition_category,v_allowed_values FROM catalog.product_specification_definitions WHERE specification_definition_id=NEW.specification_definition_id AND is_active=TRUE FOR SHARE; IF NOT FOUND THEN RAISE EXCEPTION 'Specification definition does not exist or is inactive'; END IF; IF NEW.product_id IS NOT NULL THEN SELECT product_category_id INTO v_owner_category FROM catalog.products WHERE product_id=NEW.product_id FOR SHARE; IF NOT FOUND THEN RAISE EXCEPTION 'Product does not exist'; END IF; v_owner_product:=NEW.product_id; IF v_applies_to NOT IN ('PRODUCT','BOTH') THEN RAISE EXCEPTION 'Specification definition does not apply to products'; END IF; ELSE SELECT product_id INTO v_owner_product FROM catalog.product_variants WHERE product_variant_id=NEW.product_variant_id FOR SHARE; IF NOT FOUND THEN RAISE EXCEPTION 'Product variant does not exist'; END IF; SELECT product_category_id INTO v_owner_category FROM catalog.products WHERE product_id=v_owner_product FOR SHARE; IF NOT FOUND THEN RAISE EXCEPTION 'Variant parent product does not exist'; END IF; IF v_applies_to NOT IN ('VARIANT','BOTH') THEN RAISE EXCEPTION 'Specification definition does not apply to variants'; END IF; END IF; IF v_scope_type='PRODUCT' AND v_definition_product<>v_owner_product THEN RAISE EXCEPTION 'Product-specific specification belongs to another product'; END IF; IF v_scope_type='CATEGORY' AND v_definition_category<>v_owner_category THEN RAISE EXCEPTION 'Specification category does not match product category'; END IF; IF v_data_type='TEXT' AND NEW.text_value IS NULL THEN RAISE EXCEPTION 'TEXT specification requires text_value'; ELSIF v_data_type='NUMERIC' AND NEW.numeric_value IS NULL THEN RAISE EXCEPTION 'NUMERIC specification requires numeric_value'; ELSIF v_data_type='BOOLEAN' AND NEW.boolean_value IS NULL THEN RAISE EXCEPTION 'BOOLEAN specification requires boolean_value'; ELSIF v_data_type='DATE' AND NEW.date_value IS NULL THEN RAISE EXCEPTION 'DATE specification requires date_value'; ELSIF v_data_type='JSON' AND NEW.json_value IS NULL THEN RAISE EXCEPTION 'JSON specification requires json_value'; END IF; IF v_allowed_values IS NOT NULL THEN CASE v_data_type WHEN 'TEXT' THEN v_actual_value:=to_jsonb(NEW.text_value); WHEN 'NUMERIC' THEN v_actual_value:=to_jsonb(NEW.numeric_value); WHEN 'BOOLEAN' THEN v_actual_value:=to_jsonb(NEW.boolean_value); WHEN 'DATE' THEN v_actual_value:=to_jsonb(NEW.date_value::TEXT); WHEN 'JSON' THEN v_actual_value:=NEW.json_value; END CASE; IF NOT (v_allowed_values @> jsonb_build_array(v_actual_value)) THEN RAISE EXCEPTION 'Specification value is not in the permitted values list'; END IF; END IF; RETURN NEW; END; $$;

COMMIT;
