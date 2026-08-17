-- =============================================================================
-- Migration 009 : Shipping Methods & Shipments
-- Project       : commerce-single-vendor
-- Tables        : shipping_methods, shipments
-- Depends on    : 008_orders.sql (orders)
-- =============================================================================

BEGIN;

CREATE TABLE shipping_methods (
    id                  BIGSERIAL     PRIMARY KEY,
    name                VARCHAR(100)  NOT NULL,
    carrier             VARCHAR(100),
    estimated_days_min  SMALLINT      CHECK (estimated_days_min >= 0),
    estimated_days_max  SMALLINT      CHECK (estimated_days_max IS NULL OR estimated_days_max >= estimated_days_min),
    base_rate           NUMERIC(10,2) NOT NULL DEFAULT 0 CHECK (base_rate >= 0),
    is_active           BOOLEAN       NOT NULL DEFAULT TRUE,
    created_at          TIMESTAMPTZ   NOT NULL DEFAULT now(),
    updated_at          TIMESTAMPTZ   NOT NULL DEFAULT now()
);

COMMENT ON TABLE  shipping_methods           IS 'Admin-configured shipping options.';

CREATE INDEX idx_shipping_methods_active
    ON shipping_methods (id)
    WHERE is_active = TRUE;

CREATE TABLE shipments (
    id                 BIGSERIAL   PRIMARY KEY,
    order_id           BIGINT      NOT NULL,
    order_placed_at    TIMESTAMPTZ NOT NULL,
    shipping_method_id BIGINT      REFERENCES shipping_methods(id) ON DELETE SET NULL,
    tracking_number    VARCHAR(200),
    carrier_name       VARCHAR(100),
    status             VARCHAR(30) NOT NULL DEFAULT 'pending'
                                   CHECK (status IN ('pending', 'dispatched', 'in_transit', 'delivered', 'failed', 'returned')),
    shipped_at         TIMESTAMPTZ,
    estimated_delivery TIMESTAMPTZ,
    delivered_at       TIMESTAMPTZ,
    carrier_response   JSONB,
    created_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT fk_shipments_order
        FOREIGN KEY (order_id, order_placed_at)
        REFERENCES orders (id, placed_at)
        ON DELETE RESTRICT
);

COMMENT ON TABLE  shipments                 IS 'Shipment records. Supports partial fulfilment.';

CREATE INDEX idx_shipments_order
    ON shipments (order_id, order_placed_at);

CREATE INDEX idx_shipments_tracking
    ON shipments (tracking_number)
    WHERE tracking_number IS NOT NULL;

COMMIT;
