-- =============================================================================
-- Migration 011 : Payments, Payment Attempts, Transactions & Webhook Events
-- Project       : commerce-single-vendor
-- Tables        : payments, payment_attempts, payment_transactions,
--                 payment_webhook_events
-- Depends on    : 008_orders.sql (orders)
--                 010_payment_gateways.sql (payment_gateways)
--                 001_extensions_enums.sql (payment_status_enum)
-- =============================================================================

BEGIN;

CREATE TABLE payments (
    id                 BIGSERIAL           PRIMARY KEY,
    public_id          UUID                UNIQUE NOT NULL DEFAULT gen_random_uuid(),
    order_id           BIGINT              NOT NULL,
    order_placed_at    TIMESTAMPTZ         NOT NULL,
    gateway_id         BIGINT              NOT NULL REFERENCES payment_gateways(id) ON DELETE RESTRICT,
    payment_method     VARCHAR(20)         NOT NULL CHECK (payment_method IN ('full', 'installment')),
    amount             NUMERIC(12,2)       NOT NULL CHECK (amount > 0),
    currency           CHAR(3)             NOT NULL DEFAULT 'SAR',
    status             payment_status_enum NOT NULL DEFAULT 'pending',
    idempotency_key    VARCHAR(200)        UNIQUE NOT NULL,
    gateway_payment_id VARCHAR(200),
    gateway_response   JSONB,
    created_at         TIMESTAMPTZ         NOT NULL DEFAULT now(),
    updated_at         TIMESTAMPTZ         NOT NULL DEFAULT now(),
    CONSTRAINT uq_payments_per_order UNIQUE (order_id, order_placed_at),
    CONSTRAINT fk_payments_order
        FOREIGN KEY (order_id, order_placed_at)
        REFERENCES orders (id, placed_at)
        ON DELETE RESTRICT
);

COMMENT ON TABLE  payments                   IS 'Payment intent — one per order.';

CREATE INDEX idx_payments_order
    ON payments (order_id, order_placed_at);

CREATE INDEX idx_payments_status
    ON payments (status);

CREATE INDEX idx_payments_gateway
    ON payments (gateway_id, status);

CREATE TABLE payment_attempts (
    id                    BIGSERIAL   PRIMARY KEY,
    payment_id            BIGINT      NOT NULL REFERENCES payments(id) ON DELETE RESTRICT,
    attempt_number        SMALLINT    NOT NULL DEFAULT 1 CHECK (attempt_number >= 1),
    gateway_transaction_id VARCHAR(200),
    amount                NUMERIC(12,2) NOT NULL CHECK (amount > 0),
    currency              CHAR(3)     NOT NULL DEFAULT 'SAR',
    status                VARCHAR(30) NOT NULL DEFAULT 'pending'
                                      CHECK (status IN ('pending', 'success', 'failed', 'cancelled', 'expired')),
    failure_code          VARCHAR(100),
    failure_message       TEXT,
    gateway_response      JSONB,
    attempted_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    completed_at          TIMESTAMPTZ,
    CONSTRAINT uq_payment_attempt_number UNIQUE (payment_id, attempt_number)
);

COMMENT ON TABLE  payment_attempts                    IS 'One row per charge attempt.';

CREATE INDEX idx_attempts_payment
    ON payment_attempts (payment_id, attempted_at DESC);

CREATE TABLE payment_transactions (
    id                    BIGSERIAL   PRIMARY KEY,
    payment_id            BIGINT      NOT NULL REFERENCES payments(id) ON DELETE RESTRICT,
    attempt_id            BIGINT      REFERENCES payment_attempts(id) ON DELETE RESTRICT,
    transaction_type      VARCHAR(30) NOT NULL
                                      CHECK (transaction_type IN ('charge', 'refund', 'chargeback', 'adjustment')),
    gateway_transaction_id VARCHAR(200) UNIQUE NOT NULL,
    amount                NUMERIC(12,2) NOT NULL CHECK (amount > 0),
    currency              CHAR(3)     NOT NULL DEFAULT 'SAR',
    settled_at            TIMESTAMPTZ,
    metadata              JSONB       NOT NULL DEFAULT '{}',
    created_at            TIMESTAMPTZ NOT NULL DEFAULT now()
);

COMMENT ON TABLE  payment_transactions                        IS 'Settled financial movements. Used for reconciliation.';

CREATE INDEX idx_transactions_payment
    ON payment_transactions (payment_id, created_at DESC);

CREATE INDEX idx_transactions_type
    ON payment_transactions (transaction_type, settled_at DESC);

CREATE TABLE payment_webhook_events (
    id               BIGSERIAL   PRIMARY KEY,
    gateway_id       BIGINT      NOT NULL REFERENCES payment_gateways(id) ON DELETE RESTRICT,
    event_type       VARCHAR(100) NOT NULL,
    gateway_event_id VARCHAR(200) UNIQUE NOT NULL,
    payload          JSONB        NOT NULL,
    processed        BOOLEAN      NOT NULL DEFAULT FALSE,
    processed_at     TIMESTAMPTZ,
    error_message    TEXT,
    created_at       TIMESTAMPTZ  NOT NULL DEFAULT now()
);

COMMENT ON TABLE  payment_webhook_events                  IS 'Raw inbound gateway webhook events.';

CREATE INDEX idx_webhooks_pending
    ON payment_webhook_events (created_at ASC)
    WHERE processed = FALSE;

CREATE INDEX idx_webhooks_gateway_type
    ON payment_webhook_events (gateway_id, event_type, created_at DESC);

COMMIT;
