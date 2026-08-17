-- =============================================================================
-- Migration 012 : Installment Plans, Installments & Refunds
-- Project       : commerce-single-vendor
-- Tables        : installment_plans, installments, refunds
-- Depends on    : 011_payments.sql (payments, payment_transactions)
--                 002_identity_auth.sql (users)
-- =============================================================================

BEGIN;

CREATE TABLE installment_plans (
    id                     BIGSERIAL   PRIMARY KEY,
    payment_id             BIGINT      UNIQUE NOT NULL REFERENCES payments(id) ON DELETE RESTRICT,
    gateway_plan_id        VARCHAR(200),
    number_of_installments SMALLINT    NOT NULL CHECK (number_of_installments IN (3, 4, 6)),
    installment_amount     NUMERIC(12,2) NOT NULL CHECK (installment_amount > 0),
    first_payment_date     DATE        NOT NULL,
    frequency              VARCHAR(20) NOT NULL DEFAULT 'monthly'
                                       CHECK (frequency IN ('monthly', 'biweekly', 'weekly')),
    status                 VARCHAR(30) NOT NULL DEFAULT 'active'
                                       CHECK (status IN ('active', 'completed', 'defaulted', 'cancelled')),
    created_at             TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at             TIMESTAMPTZ NOT NULL DEFAULT now()
);

COMMENT ON TABLE  installment_plans                      IS '1:1 with payments. Created only when payment_method = installment.';

CREATE INDEX idx_installment_plans_payment
    ON installment_plans (payment_id);

CREATE TABLE installments (
    id                    BIGSERIAL   PRIMARY KEY,
    plan_id               BIGINT      NOT NULL REFERENCES installment_plans(id) ON DELETE RESTRICT,
    installment_number    SMALLINT    NOT NULL CHECK (installment_number >= 1),
    amount                NUMERIC(12,2) NOT NULL CHECK (amount > 0),
    due_date              DATE        NOT NULL,
    paid_at               TIMESTAMPTZ,
    gateway_transaction_id VARCHAR(200),
    status                VARCHAR(30) NOT NULL DEFAULT 'pending'
                                      CHECK (status IN ('pending', 'paid', 'failed', 'overdue', 'waived')),
    created_at            TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at            TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT uq_installment_number_per_plan UNIQUE (plan_id, installment_number)
);

COMMENT ON TABLE  installments                      IS 'Individual scheduled installment payments within a plan.';

CREATE INDEX idx_installments_plan
    ON installments (plan_id, installment_number);

CREATE INDEX idx_installments_due
    ON installments (due_date, status)
    WHERE status IN ('pending', 'failed');

CREATE TABLE refunds (
    id                  BIGSERIAL    PRIMARY KEY,
    payment_id          BIGINT       NOT NULL REFERENCES payments(id) ON DELETE RESTRICT,
    transaction_id      BIGINT       REFERENCES payment_transactions(id) ON DELETE RESTRICT,
    amount              NUMERIC(12,2) NOT NULL CHECK (amount > 0),
    reason              VARCHAR(200),
    gateway_refund_id   VARCHAR(200) UNIQUE,
    status              VARCHAR(30)  NOT NULL DEFAULT 'pending'
                                     CHECK (status IN ('pending', 'processing', 'processed', 'failed')),
    initiated_by        BIGINT       REFERENCES users(id) ON DELETE SET NULL,
    processed_at        TIMESTAMPTZ,
    created_at          TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at          TIMESTAMPTZ  NOT NULL DEFAULT now()
);

COMMENT ON TABLE  refunds                   IS 'Partial or full refund records.';

CREATE INDEX idx_refunds_payment
    ON refunds (payment_id, created_at DESC);

COMMIT;
