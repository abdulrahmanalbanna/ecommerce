-- =============================================================================
-- Migration 014 : Product Reviews
-- Project       : commerce-single-vendor
-- Tables        : product_reviews
-- Depends on    : 005_products_attributes_variants.sql (products)
--                 002_identity_auth.sql (users)
--                 008_orders.sql (order_items)
-- Design notes  :
--   - Reviews default to is_approved = FALSE (admin moderation required).
--   - order_item_id links review to a verified purchase (prevents fake reviews).
--   - UNIQUE(user_id, product_id): one review per product per customer.
--   - search_vector supports full-text search across review title and body.
--     Populated by trigger defined in 018_functions_triggers.sql.
-- =============================================================================

BEGIN;

CREATE TABLE product_reviews (
    id            BIGSERIAL   PRIMARY KEY,
    product_id    BIGINT      NOT NULL REFERENCES products(id) ON DELETE CASCADE,
    user_id       BIGINT      REFERENCES users(id) ON DELETE SET NULL,
    -- Link to the specific order line item to verify purchase.
    -- NULL allowed: some systems allow reviews from verified buyers identified by email.
    order_item_id BIGINT      REFERENCES order_items(id) ON DELETE SET NULL,
    rating        SMALLINT    NOT NULL CHECK (rating BETWEEN 1 AND 5),
    title         VARCHAR(200),
    body          TEXT,
    -- Reviews start unapproved. Admin must approve before they are visible to customers.
    is_approved   BOOLEAN     NOT NULL DEFAULT FALSE,
    -- Incremented when other customers mark the review as helpful.
    helpful_votes INT         NOT NULL DEFAULT 0 CHECK (helpful_votes >= 0),
    -- TSVECTOR for full-text search across review content.
    -- Updated by trigger in 018_functions_triggers.sql.
    search_vector TSVECTOR,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    -- One review per product per customer.
    CONSTRAINT uq_one_review_per_product_per_user UNIQUE (user_id, product_id)
);

COMMENT ON TABLE  product_reviews              IS 'Product reviews. Admin-moderated (is_approved = FALSE by default). Verified purchase via order_item_id.';
COMMENT ON COLUMN product_reviews.is_approved  IS 'FALSE by default. Admin must approve before display. Partial index on is_approved = TRUE for display queries.';
COMMENT ON COLUMN product_reviews.order_item_id IS 'Optional FK to verified purchase. Prevents fake reviews. NULL if purchase verification is relaxed.';
COMMENT ON COLUMN product_reviews.search_vector IS 'TSVECTOR: title + body. Updated by trigger. GIN-indexed for full-text review search.';

-- Partial index: approved reviews are what customers see (most frequent query path)
CREATE INDEX idx_reviews_approved_by_product
    ON product_reviews (product_id, created_at DESC)
    WHERE is_approved = TRUE;

-- GIN index for full-text review search (search within reviews)
CREATE INDEX idx_reviews_fts
    ON product_reviews USING GIN (search_vector);

-- Admin moderation queue: unapproved reviews ordered by creation time
CREATE INDEX idx_reviews_moderation_queue
    ON product_reviews (created_at ASC)
    WHERE is_approved = FALSE;

-- Per-user review history
CREATE INDEX idx_reviews_user
    ON product_reviews (user_id, created_at DESC)
    WHERE user_id IS NOT NULL;

COMMIT;
