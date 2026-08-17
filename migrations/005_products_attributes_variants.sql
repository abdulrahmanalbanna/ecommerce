-- =============================================================================
-- Migration 005 : Products, Attribute Definitions & Product Variants
-- Project       : commerce-single-vendor
-- Tables        : products, attribute_definitions, product_variants
-- Depends on    : 004_categories.sql (categories)
-- Design notes  :
--   - Single category per product (confirmed: no product_categories join table)
--   - JSONB used for specifications and media (schema-free, variable structure)
--   - TEXT[] used for tags (genuine benefit: GIN containment, avoids join table)
--   - search_vector populated by trigger defined in 018_functions_triggers.sql
--   - cost_price on variants is admin-only and must never be exposed to customers
-- =============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- PRODUCTS
-- Master product catalog. One record per product, regardless of variants.
-- ---------------------------------------------------------------------------
CREATE TABLE products (
    id                BIGSERIAL    PRIMARY KEY,
    -- UUID exposed to external APIs and customer-facing URLs.
    -- Internal BIGSERIAL id never crosses the API boundary.
    public_id         UUID         UNIQUE NOT NULL DEFAULT gen_random_uuid(),
    -- Confirmed: single category per product. Direct FK, no join table.
    category_id       BIGINT       NOT NULL REFERENCES categories(id) ON DELETE RESTRICT,
    -- URL slug: globally unique, SEO-friendly.
    slug              VARCHAR(300) UNIQUE NOT NULL,
    name              VARCHAR(300) NOT NULL,
    description       TEXT,
    short_description TEXT,
    brand             VARCHAR(150),
    -- TEXT[] for tags. GIN index enables: tags @> ARRAY['sale','new']
    -- Justification: avoids a product_tags join table for this common, simple use case.
    tags              TEXT[]       NOT NULL DEFAULT '{}',
    -- JSONB array of media objects. Schema per element:
    --   { "url": "...", "alt": "...", "position": 1, "type": "image" }
    -- Not normalized because: media count varies; fields may differ by type.
    media             JSONB        NOT NULL DEFAULT '[]',
    -- JSONB key-value product specs. Examples:
    --   { "color": "Red", "material": "Cotton", "warranty_years": 2 }
    -- Enables faceted filtering (specifications @> '{"color":"Red"}') with GIN index.
    -- New attributes added without schema migration.
    specifications    JSONB        NOT NULL DEFAULT '{}',
    is_active         BOOLEAN      NOT NULL DEFAULT TRUE,
    is_featured       BOOLEAN      NOT NULL DEFAULT FALSE,
    -- Publication state machine: draft → published → archived.
    -- Customers see only 'published' products.
    status            VARCHAR(30)  NOT NULL DEFAULT 'draft'
                                   CHECK (status IN ('draft', 'published', 'archived')),
    seo_title         VARCHAR(300),
    seo_description   TEXT,
    -- TSVECTOR for full-text search. Updated by trigger (018_functions_triggers.sql).
    -- Combines: name (weight A), brand (weight B), short_description (weight C), description (weight D).
    search_vector     TSVECTOR,
    created_at        TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at        TIMESTAMPTZ  NOT NULL DEFAULT now(),
    -- Soft delete: products with existing orders are never hard-deleted.
    -- order_items.product_snapshot preserves the data at order time.
    deleted_at        TIMESTAMPTZ
);

COMMENT ON TABLE  products               IS 'Product master catalog. One row per product. Variants (SKUs) are in product_variants.';
COMMENT ON COLUMN products.public_id     IS 'UUID for external API use. Internal BIGSERIAL id never leaves the backend.';
COMMENT ON COLUMN products.category_id   IS 'Single-category assignment (confirmed design decision). ON DELETE RESTRICT.';
COMMENT ON COLUMN products.tags          IS 'TEXT[]: GIN-indexed array. Enables: tags @> ARRAY[''sale''] without a join table.';
COMMENT ON COLUMN products.media         IS 'JSONB array: [{url, alt, position, type}]. Variable count and fields per product.';
COMMENT ON COLUMN products.specifications IS 'Schema-free JSONB specs. GIN index supports faceted search: specifications @> ''{...}''.';
COMMENT ON COLUMN products.search_vector IS 'TSVECTOR updated by trigger in 018_functions_triggers.sql. Covers name + brand + descriptions.';
COMMENT ON COLUMN products.deleted_at    IS 'Soft delete. Preserves referential integrity for order_items FK.';

-- Partial index for homepage/banner featured product widgets
CREATE INDEX idx_products_featured
    ON products (id)
    WHERE is_featured = TRUE AND status = 'published' AND deleted_at IS NULL;

-- GIN index: full-text search via search_vector (populated by trigger)
CREATE INDEX idx_products_fts
    ON products USING GIN (search_vector);

-- GIN index: JSONB containment search on specifications
-- Enables: specifications @> '{"color": "Red", "size": "XL"}'
CREATE INDEX idx_products_specifications
    ON products USING GIN (specifications);

-- GIN index: TEXT[] containment on tags
-- Enables: tags @> ARRAY['sale'] AND tags @> ARRAY['new']
CREATE INDEX idx_products_tags
    ON products USING GIN (tags);

-- Covering index: category listing pages avoid heap fetch for these columns
CREATE INDEX idx_products_category_cover
    ON products (category_id, id)
    INCLUDE (name, slug, is_featured, status)
    WHERE status = 'published' AND deleted_at IS NULL;

-- ---------------------------------------------------------------------------
-- ATTRIBUTE DEFINITIONS
-- Catalog of admin-defined attribute types. Supplements the free-form JSONB specs.
-- Used by the admin panel to show structured attribute fields on product forms.
-- ---------------------------------------------------------------------------
CREATE TABLE attribute_definitions (
    id            BIGSERIAL    PRIMARY KEY,
    name          VARCHAR(100) UNIQUE NOT NULL,
    display_name  VARCHAR(200) NOT NULL,
    type          VARCHAR(30)  NOT NULL
                  CHECK (type IN ('text', 'number', 'boolean', 'select', 'multiselect')),
    -- Unit of measurement for display: "cm", "kg", "inch", "GB"
    unit          VARCHAR(30),
    -- If TRUE: attribute appears in the product filter/facet panel
    is_filterable BOOLEAN      NOT NULL DEFAULT FALSE,
    is_required   BOOLEAN      NOT NULL DEFAULT FALSE,
    sort_order    INT          NOT NULL DEFAULT 0
);

COMMENT ON TABLE  attribute_definitions              IS 'Admin-defined attribute types for structured product specs display on forms.';
COMMENT ON COLUMN attribute_definitions.name         IS 'Machine name used as JSONB key in product_variants.attributes. e.g. color, size.';
COMMENT ON COLUMN attribute_definitions.is_filterable IS 'If TRUE, this attribute appears in the customer filter/facet panel.';

-- ---------------------------------------------------------------------------
-- PRODUCT VARIANTS (SKUs)
-- Each row is a specific, purchasable version of a product.
-- A product with no configurable options still has at least one variant.
-- ---------------------------------------------------------------------------
CREATE TABLE product_variants (
    id               BIGSERIAL      PRIMARY KEY,
    product_id       BIGINT         NOT NULL REFERENCES products(id) ON DELETE CASCADE,
    -- SKU: globally unique across the entire catalog. Used for barcode/warehouse ops.
    sku              VARCHAR(100)   UNIQUE NOT NULL,
    -- Human-readable variant name: "Red / XL", "128GB / Space Grey"
    name             VARCHAR(300),
    -- Selling price. CHECK enforces non-negative. NUMERIC(12,2) = exact decimal.
    price            NUMERIC(12,2)  NOT NULL CHECK (price >= 0),
    -- Original/crossed-out price for displaying "was X, now Y" promotions.
    compare_at_price NUMERIC(12,2)  CHECK (compare_at_price IS NULL OR compare_at_price >= price),
    -- Internal cost price for margin calculation. NEVER expose to customers.
    cost_price       NUMERIC(12,2)  CHECK (cost_price IS NULL OR cost_price >= 0),
    weight_grams     INT            CHECK (weight_grams IS NULL OR weight_grams > 0),
    -- Shipping box dimensions. Schema: { "length": 30, "width": 20, "height": 10, "unit": "cm" }
    dimensions       JSONB,
    -- Attribute combination for this variant.
    -- Keys match attribute_definitions.name for structured display.
    -- Example: { "color": "Red", "size": "XL" }
    attributes       JSONB          NOT NULL DEFAULT '{}',
    -- Variant-specific images that override or supplement product-level media.
    media            JSONB          NOT NULL DEFAULT '[]',
    is_active        BOOLEAN        NOT NULL DEFAULT TRUE,
    created_at       TIMESTAMPTZ    NOT NULL DEFAULT now(),
    updated_at       TIMESTAMPTZ    NOT NULL DEFAULT now(),
    -- Soft delete: preserves order_items.variant_id FK referential integrity when variant is discontinued.
    deleted_at       TIMESTAMPTZ
);

COMMENT ON TABLE  product_variants               IS 'Purchasable SKUs. Each variant has its own price, SKU code, attributes, and inventory row.';
COMMENT ON COLUMN product_variants.sku           IS 'Globally unique Stock-Keeping Unit code. Used in warehouse and barcode systems.';
COMMENT ON COLUMN product_variants.cost_price    IS 'INTERNAL only. Gross margin = price - cost_price. NEVER include in customer API responses.';
COMMENT ON COLUMN product_variants.compare_at_price IS 'Crossed-out "was" price. Constraint: must be >= price (or NULL).';
COMMENT ON COLUMN product_variants.attributes    IS 'JSONB variant attribute values: {"color":"Red","size":"XL"}. Keys should match attribute_definitions.name.';
COMMENT ON COLUMN product_variants.deleted_at    IS 'Soft delete timestamp. Preserves order_items FK integrity.';

CREATE INDEX idx_variants_product_id
    ON product_variants (product_id);

-- Partial index: active, non-deleted variants are the 99% case for customer-facing queries
CREATE INDEX idx_variants_active_by_product
    ON product_variants (product_id)
    WHERE is_active = TRUE AND deleted_at IS NULL;

-- GIN index: enables filtering by attribute combination
-- e.g. WHERE attributes @> '{"color": "Red"}' for color-filter pages
CREATE INDEX idx_variants_attributes
    ON product_variants USING GIN (attributes);

COMMIT;
