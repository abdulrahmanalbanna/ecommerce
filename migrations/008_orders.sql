-- =============================================================================
-- Migration 008 : Orders, Order Items & Order Events
-- Project       : commerce-single-vendor
-- Tables        : orders (RANGE-partitioned monthly), order_items, order_events (RANGE-partitioned)
-- Depends on    : 002_identity_auth.sql (users)
--                 001_extensions_enums.sql (order_status_enum)
--                 005_products_attributes_variants.sql (product_variants)
-- =============================================================================

BEGIN;

CREATE SEQUENCE orders_id_seq
    AS BIGINT
    START 1
    INCREMENT 1
    CACHE 100;

CREATE TABLE orders (
    id               BIGINT           NOT NULL DEFAULT nextval('orders_id_seq'),
    public_id        UUID             NOT NULL DEFAULT gen_random_uuid(),
    user_id          BIGINT           NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    status           order_status_enum NOT NULL DEFAULT 'pending',
    subtotal         NUMERIC(12,2)    NOT NULL CHECK (subtotal >= 0),
    discount_amount  NUMERIC(12,2)    NOT NULL DEFAULT 0 CHECK (discount_amount >= 0),
    shipping_amount  NUMERIC(12,2)    NOT NULL DEFAULT 0 CHECK (shipping_amount >= 0),
    tax_amount       NUMERIC(12,2)    NOT NULL DEFAULT 0 CHECK (tax_amount >= 0),
    total_amount     NUMERIC(12,2)    NOT NULL CHECK (total_amount >= 0),
    currency         CHAR(3)          NOT NULL DEFAULT 'SAR',
    coupon_code      VARCHAR(50),
    notes            TEXT,
    shipping_address JSONB            NOT NULL,
    billing_address  JSONB,
    metadata         JSONB            NOT NULL DEFAULT '{}',
    ip_address       INET,
    placed_at        TIMESTAMPTZ      NOT NULL DEFAULT now(),
    confirmed_at     TIMESTAMPTZ,
    shipped_at       TIMESTAMPTZ,
    delivered_at     TIMESTAMPTZ,
    cancelled_at     TIMESTAMPTZ,
    created_at       TIMESTAMPTZ      NOT NULL DEFAULT now(),
    updated_at       TIMESTAMPTZ      NOT NULL DEFAULT now(),
    PRIMARY KEY (id, placed_at),
    CONSTRAINT uq_orders_public_id UNIQUE (public_id, placed_at)
) PARTITION BY RANGE (placed_at);

COMMENT ON TABLE  orders                  IS 'Order master table. RANGE-partitioned by placed_at (monthly). PK is composite (id, placed_at) — required by PostgreSQL partitioning rules.';
COMMENT ON COLUMN orders.public_id        IS 'Customer-facing order reference (in emails, tracking pages). Internal id stays private.';
COMMENT ON COLUMN orders.user_id          IS 'ON DELETE RESTRICT: cannot delete a user who has orders. Soft-delete users instead.';
COMMENT ON COLUMN orders.currency         IS 'SAR — single-currency (confirmed). Constant value; no conversion logic needed.';
COMMENT ON COLUMN orders.shipping_address IS 'JSONB snapshot of address at order placement time. Source of truth for fulfillment.';
COMMENT ON COLUMN orders.placed_at        IS 'Partition key. MUST be included in all queries for partition pruning to activate.';
COMMENT ON COLUMN orders.metadata         IS 'Free-form JSONB for gateway hints, A/B test variants, or integration flags.';

-- ---------------------------------------------------------------------------
-- GLOBAL UNIQUENESS LOOKUP FOR orders.public_id
-- Enforces true global PRIMARY KEY (public_id) across all monthly partitions.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS order_public_ids (
    public_id  UUID        PRIMARY KEY,
    order_id   BIGINT      NOT NULL,
    placed_at  TIMESTAMPTZ NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

COMMENT ON TABLE order_public_ids IS 'Global lookup table providing guaranteed global uniqueness for orders.public_id across all monthly partitions.';

CREATE OR REPLACE FUNCTION fn_register_order_public_id()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    INSERT INTO order_public_ids (public_id, order_id, placed_at)
    VALUES (NEW.public_id, NEW.id, NEW.placed_at);
    RETURN NEW;
EXCEPTION
    WHEN unique_violation THEN
        RAISE EXCEPTION 'Global public_id collision detected for UUID %', NEW.public_id
            USING ERRCODE = '23505';
END;
$$;

DROP TRIGGER IF EXISTS trg_orders_register_public_id ON orders;
CREATE TRIGGER trg_orders_register_public_id
    BEFORE INSERT ON orders
    FOR EACH ROW EXECUTE FUNCTION fn_register_order_public_id();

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
            tname   := format('orders_%s_%s', y, lpad(m::TEXT, 2, '0'));
            EXECUTE format(
                'CREATE TABLE IF NOT EXISTS %I
                 PARTITION OF orders
                 FOR VALUES FROM (%L) TO (%L)',
                tname, p_start, p_end
            );
        END LOOP;
    END LOOP;
END;
$$;

CREATE TABLE orders_default PARTITION OF orders DEFAULT;

CREATE INDEX idx_orders_user_history
    ON orders (user_id, placed_at DESC);

CREATE INDEX idx_orders_status
    ON orders (status, placed_at DESC);

CREATE INDEX idx_orders_active
    ON orders (status, placed_at DESC)
    WHERE status IN ('pending', 'payment_pending', 'confirmed', 'processing');

CREATE INDEX idx_orders_placed_at_brin
    ON orders USING BRIN (placed_at);

CREATE INDEX idx_orders_user_cover
    ON orders (user_id, placed_at DESC)
    INCLUDE (status, total_amount, public_id);

CREATE TABLE order_items (
    id               BIGSERIAL     PRIMARY KEY,
    order_id         BIGINT        NOT NULL,
    order_placed_at  TIMESTAMPTZ   NOT NULL,
    variant_id       BIGINT        NOT NULL REFERENCES product_variants(id) ON DELETE RESTRICT,
    product_snapshot JSONB         NOT NULL,
    sku              VARCHAR(100)  NOT NULL,
    name             TEXT          NOT NULL,
    quantity         INT           NOT NULL CHECK (quantity > 0),
    unit_price       NUMERIC(12,2) NOT NULL CHECK (unit_price >= 0),
    total_price      NUMERIC(12,2) NOT NULL CHECK (total_price >= 0),
    created_at       TIMESTAMPTZ   NOT NULL DEFAULT now(),
    CONSTRAINT fk_order_items_order
        FOREIGN KEY (order_id, order_placed_at)
        REFERENCES orders (id, placed_at)
        ON DELETE RESTRICT
);

COMMENT ON TABLE  order_items                IS 'Immutable line items. product_snapshot preserves state at purchase time.';

CREATE INDEX idx_order_items_order
    ON order_items (order_id, order_placed_at);

CREATE INDEX idx_order_items_variant
    ON order_items (variant_id);

CREATE SEQUENCE order_events_id_seq
    AS BIGINT
    START 1
    INCREMENT 1
    CACHE 100;

CREATE TABLE order_events (
    id              BIGINT            NOT NULL DEFAULT nextval('order_events_id_seq'),
    order_id        BIGINT            NOT NULL,
    order_placed_at TIMESTAMPTZ       NOT NULL,
    from_status     order_status_enum,
    to_status       order_status_enum NOT NULL,
    triggered_by    BIGINT            REFERENCES users(id) ON DELETE SET NULL,
    note            TEXT,
    metadata        JSONB,
    created_at      TIMESTAMPTZ       NOT NULL DEFAULT now(),
    PRIMARY KEY (id, created_at),
    CONSTRAINT fk_order_events_order
        FOREIGN KEY (order_id, order_placed_at)
        REFERENCES orders (id, placed_at)
) PARTITION BY RANGE (created_at);

COMMENT ON TABLE  order_events              IS 'Append-only order lifecycle event log.';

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
            tname   := format('order_events_%s_%s', y, lpad(m::TEXT, 2, '0'));
            EXECUTE format(
                'CREATE TABLE IF NOT EXISTS %I
                 PARTITION OF order_events
                 FOR VALUES FROM (%L) TO (%L)',
                tname, p_start, p_end
            );
        END LOOP;
    END LOOP;
END;
$$;

CREATE TABLE order_events_default PARTITION OF order_events DEFAULT;

CREATE INDEX idx_order_events_brin
    ON order_events USING BRIN (created_at);

CREATE INDEX idx_order_events_order
    ON order_events (order_id, order_placed_at, created_at DESC);

COMMIT;
