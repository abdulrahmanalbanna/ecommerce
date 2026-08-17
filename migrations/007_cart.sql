-- =============================================================================
-- Migration 007 : Shopping Cart
-- Project       : commerce-single-vendor
-- Tables        : carts, cart_items
-- Depends on    : 005_products_attributes_variants.sql (product_variants)
--                 002_identity_auth.sql (users)
-- =============================================================================

BEGIN;

CREATE TABLE carts (
    id          BIGSERIAL    PRIMARY KEY,
    user_id     BIGINT       UNIQUE NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    coupon_code VARCHAR(50),
    expires_at  TIMESTAMPTZ,
    created_at  TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at  TIMESTAMPTZ  NOT NULL DEFAULT now()
);

COMMENT ON TABLE  carts            IS 'One active cart per authenticated user. Ephemeral — expires and is cleaned up.';
COMMENT ON COLUMN carts.user_id    IS 'UNIQUE: enforces one cart per user. No guest carts (confirmed design decision).';

CREATE TABLE cart_items (
    id         BIGSERIAL   PRIMARY KEY,
    cart_id    BIGINT      NOT NULL REFERENCES carts(id) ON DELETE CASCADE,
    variant_id BIGINT      NOT NULL REFERENCES product_variants(id) ON DELETE CASCADE,
    quantity   INT         NOT NULL DEFAULT 1 CHECK (quantity > 0),
    added_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT uq_cart_items_cart_variant UNIQUE (cart_id, variant_id)
);

COMMENT ON TABLE  cart_items           IS 'Line items in a cart. Same variant cannot appear twice (UNIQUE constraint).';

CREATE INDEX idx_cart_items_cart_id ON cart_items (cart_id);

COMMIT;
