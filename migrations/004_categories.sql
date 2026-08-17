-- =============================================================================
-- Migration 004 : Product Categories
-- Project       : commerce-single-vendor
-- Tables        : categories
-- Depends on    : 001_extensions_enums.sql (ltree extension)
-- Design note   : Self-referential hierarchy using the ltree extension.
--                 Confirmed decision: each product belongs to exactly ONE category.
--                 ON DELETE RESTRICT on parent_id prevents orphaned subtrees.
-- =============================================================================

BEGIN;

CREATE TABLE categories (
    id          BIGSERIAL    PRIMARY KEY,
    parent_id   BIGINT       REFERENCES categories(id) ON DELETE RESTRICT,
    slug        VARCHAR(200) UNIQUE NOT NULL,
    name        VARCHAR(200) NOT NULL,
    description TEXT,
    image_url   TEXT,
    is_active   BOOLEAN      NOT NULL DEFAULT TRUE,
    sort_order  INT          NOT NULL DEFAULT 0,
    path        LTREE        UNIQUE NOT NULL,
    depth       SMALLINT     NOT NULL DEFAULT 0 CHECK (depth >= 0),
    created_at  TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at  TIMESTAMPTZ  NOT NULL DEFAULT now()
);

COMMENT ON TABLE  categories           IS 'Hierarchical product category tree. Uses ltree for O(1) subtree and ancestor queries.';
COMMENT ON COLUMN categories.parent_id IS 'NULL = root category. ON DELETE RESTRICT prevents deleting a parent with children.';
COMMENT ON COLUMN categories.slug      IS 'URL-safe unique identifier. Used in SEO category URLs. Must be globally unique.';
COMMENT ON COLUMN categories.path      IS 'ltree label path mirroring the category hierarchy.';
COMMENT ON COLUMN categories.depth     IS 'Cached tree depth (0-based). Root = 0. Avoids counting hops at query time.';

-- B-Tree index: child lookup by parent (common admin tree-rendering query)
CREATE INDEX idx_categories_parent_id
    ON categories (parent_id);

-- GiST index on ltree path: enables subtree (<@) and ancestor (@>) queries in O(log n).
CREATE INDEX idx_categories_path_gist
    ON categories USING GIST (path);

-- B-Tree index on ltree path: enables exact match and lexicographic ordering.
CREATE INDEX idx_categories_path_btree
    ON categories USING BTREE (path);

-- Partial index: only active categories are shown to customers.
CREATE INDEX idx_categories_active_sorted
    ON categories (parent_id, sort_order, id)
    WHERE is_active = TRUE;

COMMIT;
