-- =============================================================================
-- Migration 003 : Customer Profiles & Addresses
-- Project       : commerce-single-vendor
-- Tables        : customer_profiles, addresses
-- Depends on    : 002_identity_auth.sql (users)
-- Design note   : customer_profiles is 1:1 with users (auth table stays lean).
--                 Addresses use soft delete to preserve order snapshot history.
--                 GiST/PostGIS geolocation column: CONFIRMED deferred to Phase 2.
-- =============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- CUSTOMER PROFILES
-- Extends users with profile data. Kept separate to keep the auth table lean.
-- ---------------------------------------------------------------------------
CREATE TABLE customer_profiles (
    id            BIGSERIAL    PRIMARY KEY,
    -- UNIQUE enforces the 1:1 relationship with users at the database level.
    user_id       BIGINT       UNIQUE NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    first_name    VARCHAR(100) NOT NULL,
    last_name     VARCHAR(100) NOT NULL,
    date_of_birth DATE,
    gender        VARCHAR(20),
    avatar_url    TEXT,
    -- Flexible JSONB for per-customer preferences.
    preferences   JSONB        NOT NULL DEFAULT '{}',
    created_at    TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at    TIMESTAMPTZ  NOT NULL DEFAULT now()
);

COMMENT ON TABLE  customer_profiles             IS '1:1 extension of users. Profile data separated from auth table for single-responsibility.';
COMMENT ON COLUMN customer_profiles.user_id     IS 'UNIQUE: enforces 1:1 with users. CASCADE: profile deleted when account is deleted.';
COMMENT ON COLUMN customer_profiles.preferences IS 'Schema-free JSONB: notification channels, language, display preferences.';

-- ---------------------------------------------------------------------------
-- ADDRESSES
-- Customer address book. Soft-deleted to preserve history referenced by order snapshots.
-- ---------------------------------------------------------------------------
CREATE TABLE addresses (
    id             BIGSERIAL    PRIMARY KEY,
    user_id        BIGINT       NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    label          VARCHAR(50),
    recipient_name VARCHAR(200) NOT NULL,
    phone          VARCHAR(30),
    line1          TEXT         NOT NULL,
    line2          TEXT,
    city           VARCHAR(100) NOT NULL,
    state          VARCHAR(100),
    postal_code    VARCHAR(20),
    country_code   CHAR(2)      NOT NULL,
    is_default     BOOLEAN      NOT NULL DEFAULT FALSE,
    created_at     TIMESTAMPTZ  NOT NULL DEFAULT now(),
    deleted_at     TIMESTAMPTZ
);

COMMENT ON TABLE  addresses              IS 'Customer address book. Soft-deleted so order snapshots remain valid after address removal.';
COMMENT ON COLUMN addresses.label        IS 'Display label: Home, Work, Other. Customer-chosen nickname.';
COMMENT ON COLUMN addresses.is_default   IS 'At most ONE default per user enforced by partial unique index below.';
COMMENT ON COLUMN addresses.country_code IS 'ISO 3166-1 alpha-2. SA = Saudi Arabia (primary market for SAR currency).';
COMMENT ON COLUMN addresses.deleted_at   IS 'NULL = active. Soft delete preserves address data referenced by order shipping_address snapshots.';

-- Active address lookup per user (standard query — only non-deleted addresses shown)
CREATE INDEX idx_addresses_user_active
    ON addresses (user_id)
    WHERE deleted_at IS NULL;

-- Partial UNIQUE index: enforces exactly ONE default address per user among active addresses.
CREATE UNIQUE INDEX idx_addresses_one_default_per_user
    ON addresses (user_id)
    WHERE is_default = TRUE AND deleted_at IS NULL;

COMMIT;
