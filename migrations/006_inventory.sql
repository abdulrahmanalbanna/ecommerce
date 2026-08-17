-- =============================================================================
-- Migration 006 : Inventory & Stock Management
-- Project       : commerce-single-vendor
-- Tables        : inventory, inventory_movements (RANGE-partitioned monthly)
-- Depends on    : 005_products_attributes_variants.sql (product_variants, users)
-- Concurrency   : Architecture §6 — SELECT ... FOR UPDATE on inventory row
--                 at order placement prevents overselling and race conditions.
-- =============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- INVENTORY
-- 1:1 with product_variants. Tracks real-time stock levels.
-- ---------------------------------------------------------------------------
CREATE TABLE inventory (
    id                 BIGSERIAL   PRIMARY KEY,
    variant_id         BIGINT      UNIQUE NOT NULL REFERENCES product_variants(id) ON DELETE CASCADE,
    quantity_on_hand   INT         NOT NULL DEFAULT 0 CHECK (quantity_on_hand >= 0),
    quantity_reserved  INT         NOT NULL DEFAULT 0 CHECK (quantity_reserved >= 0),
    quantity_available INT         GENERATED ALWAYS AS (quantity_on_hand - quantity_reserved) STORED,
    reorder_point      INT         NOT NULL DEFAULT 5  CHECK (reorder_point >= 0),
    reorder_quantity   INT         NOT NULL DEFAULT 50 CHECK (reorder_quantity > 0),
    allow_backorder    BOOLEAN     NOT NULL DEFAULT FALSE,
    updated_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
    -- Business rule: reserved cannot exceed on_hand unless backorder is enabled (remediated in 022)
    CONSTRAINT chk_inventory_reserved_lte_onhand
        CHECK (allow_backorder OR quantity_reserved <= quantity_on_hand)
);

COMMENT ON TABLE  inventory                     IS '1:1 with product_variants. Use SELECT ... FOR UPDATE during order placement to serialize concurrent stock deductions.';
COMMENT ON COLUMN inventory.quantity_on_hand    IS 'Physical stock. CHECK (>= 0) is the final DB guard.';
COMMENT ON COLUMN inventory.quantity_reserved   IS 'Stock committed to pending/confirmed orders. Released on cancellation.';
COMMENT ON COLUMN inventory.quantity_available  IS 'GENERATED: on_hand - reserved. Always consistent. Use for all availability checks.';
COMMENT ON COLUMN inventory.allow_backorder     IS 'If TRUE: orders proceed even at quantity_available = 0 (pre-order model).';

-- Partial index: in-stock filter for catalog and search results.
CREATE INDEX idx_inventory_in_stock
    ON inventory (variant_id)
    WHERE quantity_available > 0;

-- Low-stock alert index for admin dashboard
CREATE INDEX idx_inventory_low_stock
    ON inventory (variant_id, quantity_available, reorder_point)
    WHERE quantity_available <= reorder_point AND quantity_available > 0;

-- ---------------------------------------------------------------------------
-- INVENTORY_MOVEMENTS (PARTITIONED — RANGE by created_at, monthly)
-- ---------------------------------------------------------------------------

CREATE SEQUENCE inventory_movements_id_seq
    AS BIGINT
    START 1
    INCREMENT 1
    CACHE 100;

CREATE TABLE inventory_movements (
    id            BIGINT       NOT NULL DEFAULT nextval('inventory_movements_id_seq'),
    variant_id    BIGINT       NOT NULL REFERENCES product_variants(id) ON DELETE RESTRICT,
    order_id      BIGINT,
    movement_type VARCHAR(30)  NOT NULL
                  CHECK (movement_type IN (
                      'purchase',    -- Stock received from supplier
                      'sale',        -- Deducted on confirmed order delivery
                      'return',      -- Restocked from customer return
                      'adjustment',  -- Manual admin correction
                      'reservation', -- Reserved at order placement
                      'release'      -- Released when order cancelled
                  )),
    quantity_delta INT         NOT NULL,
    quantity_after INT         NOT NULL,
    note          TEXT,
    created_by    BIGINT       REFERENCES users(id) ON DELETE SET NULL,
    created_at    TIMESTAMPTZ  NOT NULL DEFAULT now(),
    PRIMARY KEY (id, created_at)
) PARTITION BY RANGE (created_at);

COMMENT ON TABLE  inventory_movements              IS 'Append-only stock movement ledger. Partitioned monthly by created_at. Use BRIN for time-range queries.';

DO $$
DECLARE
    y       INT;
    m       INT;
    p_start TIMESTAMPTZ;
    p_end   TIMESTAMPTZ;
    tname   TEXT;
BEGIN
    FOR y IN 2025..2027 LOOP
        FOR m IN 1..12 LOOP
            p_start := make_timestamptz(y, m, 1, 0, 0, 0, 'UTC');
            p_end   := p_start + INTERVAL '1 month';
            tname   := format('inventory_movements_%s_%s', y, lpad(m::TEXT, 2, '0'));
            EXECUTE format(
                'CREATE TABLE IF NOT EXISTS %I
                 PARTITION OF inventory_movements
                 FOR VALUES FROM (%L) TO (%L)',
                tname, p_start, p_end
            );
        END LOOP;
    END LOOP;
END;
$$;

CREATE TABLE inventory_movements_default PARTITION OF inventory_movements DEFAULT;

CREATE INDEX idx_inv_movements_brin_created
    ON inventory_movements USING BRIN (created_at);

CREATE INDEX idx_inv_movements_variant_time
    ON inventory_movements (variant_id, created_at DESC);

COMMIT;
