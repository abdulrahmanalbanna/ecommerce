-- =============================================================================
-- Migration 010 : Payment Gateways
-- Project       : commerce-single-vendor
-- Tables        : payment_gateways
-- Depends on    : 001_extensions_enums.sql
-- =============================================================================

BEGIN;

CREATE TABLE payment_gateways (
    id                     BIGSERIAL    PRIMARY KEY,
    code                   VARCHAR(50)  UNIQUE NOT NULL,
    name                   VARCHAR(100) NOT NULL,
    supports_installments  BOOLEAN      NOT NULL DEFAULT FALSE,
    is_active              BOOLEAN      NOT NULL DEFAULT TRUE,
    config                 JSONB        NOT NULL DEFAULT '{}',
    created_at             TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at             TIMESTAMPTZ  NOT NULL DEFAULT now()
);

COMMENT ON TABLE  payment_gateways                    IS 'Payment gateway registry. Seeded with Tabby and Tamara.';

INSERT INTO payment_gateways (code, name, supports_installments, config) VALUES
(
    'tabby',
    'Tabby',
    TRUE,
    '{
        "api_version":         "v2",
        "webhook_path":        "/webhooks/tabby",
        "installment_options": [4],
        "checkout_url":        "https://api.tabby.ai/api/v2/checkout",
        "currency":            "SAR",
        "merchant_urls": {
            "success": "/checkout/success",
            "cancel":  "/checkout/cancel",
            "failure": "/checkout/failure"
        }
    }'
),
(
    'tamara',
    'Tamara',
    TRUE,
    '{
        "api_version":         "v1",
        "webhook_path":        "/webhooks/tamara",
        "installment_options": [3, 6],
        "checkout_url":        "https://api.tamara.co/checkout",
        "currency":            "SAR",
        "merchant_urls": {
            "success": "/checkout/success",
            "cancel":  "/checkout/cancel",
            "failure": "/checkout/failure"
        }
    }'
);

COMMIT;
