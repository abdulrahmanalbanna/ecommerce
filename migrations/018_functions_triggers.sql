-- =============================================================================
-- Migration 018 : Functions & Triggers
-- Project       : commerce-single-vendor
-- Depends on    : All prior table migrations
-- Contents      :
--   1. fn_set_updated_at()               — Universal updated_at maintenance trigger
--   2. fn_update_product_search_vector() — TSVECTOR maintenance for products
--   3. fn_update_review_search_vector()  — TSVECTOR maintenance for product_reviews
--   4. fn_validate_order_status_transition() — Order state machine guard trigger
--   5. fn_release_inventory_on_cancel()  — Inventory release helper (called by application)
--   6. Trigger instantiations on all relevant tables
-- =============================================================================

BEGIN;

-- ===========================================================================
-- 1. UNIVERSAL updated_at TRIGGER FUNCTION
-- Attach to every table that has an updated_at column via BEFORE UPDATE trigger.
-- ===========================================================================
CREATE OR REPLACE FUNCTION fn_set_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at = now();
    RETURN NEW;
END;
$$;

COMMENT ON FUNCTION fn_set_updated_at() IS
    'Universal BEFORE UPDATE trigger function. Sets updated_at = now() on every row modification. '
    'Attach with: CREATE TRIGGER trg_<table>_updated_at BEFORE UPDATE ON <table> '
    'FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();';

-- Attach to every table with an updated_at column
CREATE TRIGGER trg_users_updated_at
    BEFORE UPDATE ON users
    FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

CREATE TRIGGER trg_customer_profiles_updated_at
    BEFORE UPDATE ON customer_profiles
    FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

CREATE TRIGGER trg_addresses_updated_at
    BEFORE UPDATE ON addresses
    FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

CREATE TRIGGER trg_categories_updated_at
    BEFORE UPDATE ON categories
    FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

CREATE TRIGGER trg_products_updated_at
    BEFORE UPDATE ON products
    FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

CREATE TRIGGER trg_product_variants_updated_at
    BEFORE UPDATE ON product_variants
    FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

CREATE TRIGGER trg_inventory_updated_at
    BEFORE UPDATE ON inventory
    FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

CREATE TRIGGER trg_carts_updated_at
    BEFORE UPDATE ON carts
    FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

-- Trigger on partitioned orders table (PostgreSQL 13+: trigger on parent applies to all partitions)
CREATE TRIGGER trg_orders_updated_at
    BEFORE UPDATE ON orders
    FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

CREATE TRIGGER trg_shipping_methods_updated_at
    BEFORE UPDATE ON shipping_methods
    FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

CREATE TRIGGER trg_shipments_updated_at
    BEFORE UPDATE ON shipments
    FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

CREATE TRIGGER trg_payment_gateways_updated_at
    BEFORE UPDATE ON payment_gateways
    FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

CREATE TRIGGER trg_payments_updated_at
    BEFORE UPDATE ON payments
    FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

CREATE TRIGGER trg_installment_plans_updated_at
    BEFORE UPDATE ON installment_plans
    FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

CREATE TRIGGER trg_installments_updated_at
    BEFORE UPDATE ON installments
    FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

CREATE TRIGGER trg_refunds_updated_at
    BEFORE UPDATE ON refunds
    FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

CREATE TRIGGER trg_coupons_updated_at
    BEFORE UPDATE ON coupons
    FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

CREATE TRIGGER trg_product_reviews_updated_at
    BEFORE UPDATE ON product_reviews
    FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

-- ===========================================================================
-- 2. PRODUCT FULL-TEXT SEARCH VECTOR
-- Maintains products.search_vector automatically on INSERT and UPDATE.
-- Weights: A=name (highest), B=brand, C=short_description, D=description (lowest)
-- Using 'simple' text search config: works for all languages including Arabic.
-- Phase 2: Replace 'simple' with a language-specific config or pg_trgm for Arabic FTS.
-- ===========================================================================
CREATE OR REPLACE FUNCTION fn_update_product_search_vector()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.search_vector :=
        setweight(to_tsvector('simple', COALESCE(NEW.name, '')),              'A') ||
        setweight(to_tsvector('simple', COALESCE(NEW.brand, '')),             'B') ||
        setweight(to_tsvector('simple', COALESCE(NEW.short_description, '')), 'C') ||
        setweight(to_tsvector('simple', COALESCE(NEW.description, '')),       'D');
    RETURN NEW;
END;
$$;

COMMENT ON FUNCTION fn_update_product_search_vector() IS
    'Maintains products.search_vector on INSERT/UPDATE. '
    'Uses simple config (language-agnostic). '
    'Phase 2: Replace with Arabic text search config or pg_trgm for richer Arabic FTS. '
    'Weights: A=name, B=brand, C=short_description, D=description.';

CREATE TRIGGER trg_products_search_vector
    BEFORE INSERT OR UPDATE OF name, brand, short_description, description
    ON products
    FOR EACH ROW EXECUTE FUNCTION fn_update_product_search_vector();

-- ===========================================================================
-- 3. PRODUCT REVIEW FULL-TEXT SEARCH VECTOR
-- Maintains product_reviews.search_vector automatically.
-- ===========================================================================
CREATE OR REPLACE FUNCTION fn_update_review_search_vector()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.search_vector :=
        setweight(to_tsvector('simple', COALESCE(NEW.title, '')), 'A') ||
        setweight(to_tsvector('simple', COALESCE(NEW.body, '')),  'B');
    RETURN NEW;
END;
$$;

COMMENT ON FUNCTION fn_update_review_search_vector() IS
    'Maintains product_reviews.search_vector on INSERT/UPDATE of title or body. '
    'Weights: A=title, B=body.';

CREATE TRIGGER trg_reviews_search_vector
    BEFORE INSERT OR UPDATE OF title, body
    ON product_reviews
    FOR EACH ROW EXECUTE FUNCTION fn_update_review_search_vector();

-- ===========================================================================
-- 4. ORDER STATUS TRANSITION GUARD
-- Enforces the order lifecycle state machine at the database level.
-- Prevents invalid status transitions even if application code has a bug.
-- ===========================================================================
CREATE OR REPLACE FUNCTION fn_validate_order_status_transition()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    -- Allowed transitions per source status.
    -- Key  = current (OLD) status.
    -- Value = array of valid next statuses.
    allowed JSONB := '{
        "pending":          ["payment_pending", "cancelled", "failed"],
        "payment_pending":  ["confirmed", "failed", "cancelled"],
        "confirmed":        ["processing", "cancelled"],
        "processing":       ["shipped", "cancelled"],
        "shipped":          ["delivered"],
        "delivered":        ["refund_requested"],
        "refund_requested": ["refunded"],
        "cancelled":        [],
        "refunded":         [],
        "failed":           []
    }';
    valid_next TEXT[];
BEGIN
    -- No-op: status unchanged (UPDATE of other columns)
    IF OLD.status = NEW.status THEN
        RETURN NEW;
    END IF;

    -- Extract valid next statuses for the current state
    SELECT ARRAY(
        SELECT jsonb_array_elements_text(allowed -> OLD.status::TEXT)
    ) INTO valid_next;

    -- Reject transition if target status is not in the allowed list
    IF NOT (NEW.status::TEXT = ANY(valid_next)) THEN
        RAISE EXCEPTION
            'Invalid order status transition: % → %. Allowed transitions from %: [%]',
            OLD.status, NEW.status, OLD.status, array_to_string(valid_next, ', ')
            USING ERRCODE = 'P0001';
    END IF;

    -- Set the lifecycle timestamp for the new status automatically
    CASE NEW.status
        WHEN 'confirmed'        THEN NEW.confirmed_at  = COALESCE(NEW.confirmed_at,  now());
        WHEN 'shipped'          THEN NEW.shipped_at    = COALESCE(NEW.shipped_at,    now());
        WHEN 'delivered'        THEN NEW.delivered_at  = COALESCE(NEW.delivered_at,  now());
        WHEN 'cancelled'        THEN NEW.cancelled_at  = COALESCE(NEW.cancelled_at,  now());
        ELSE NULL;
    END CASE;

    RETURN NEW;
END;
$$;

COMMENT ON FUNCTION fn_validate_order_status_transition() IS
    'BEFORE UPDATE trigger on orders. Enforces state machine transitions and auto-sets '
    'lifecycle timestamps (confirmed_at, shipped_at, delivered_at, cancelled_at). '
    'Raises P0001 on invalid transition. This is a DB-level safety net — application '
    'should also validate transitions before issuing the UPDATE.';

-- Trigger on partitioned orders (fires before any UPDATE on orders or its partitions)
CREATE TRIGGER trg_orders_status_transition
    BEFORE UPDATE OF status ON orders
    FOR EACH ROW EXECUTE FUNCTION fn_validate_order_status_transition();

-- ===========================================================================
-- 5. INVENTORY RESERVE / DEDUCT / RELEASE HELPER FUNCTIONS
-- Used by application via simple function calls instead of raw UPDATE statements.
-- Centralises the locking protocol and CHECK enforcement in one place.
-- ===========================================================================

-- Reserve stock at order placement (locks the inventory row)
CREATE OR REPLACE FUNCTION fn_reserve_inventory(
    p_variant_id  BIGINT,
    p_quantity    INT
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_available INT;
BEGIN
    -- Acquire exclusive row-level lock on the inventory row.
    -- Concurrent transactions wait here until the lock is released (on COMMIT/ROLLBACK).
    -- This is the critical section that prevents overselling.
    PERFORM id
    FROM inventory
    WHERE variant_id = p_variant_id
    FOR UPDATE;

    -- Re-read inside the lock
    SELECT quantity_available
    INTO v_available
    FROM inventory
    WHERE variant_id = p_variant_id;

    IF v_available IS NULL THEN
        RAISE EXCEPTION 'Inventory record not found for variant_id = %', p_variant_id
            USING ERRCODE = 'P0002';
    END IF;

    -- Check sufficient stock
    IF v_available < p_quantity THEN
        RAISE EXCEPTION
            'Insufficient stock for variant_id = %. Available: %, Requested: %',
            p_variant_id, v_available, p_quantity
            USING ERRCODE = 'P0003';
    END IF;

    -- Atomically increment reserved (DB CHECK constraint is the last guard)
    UPDATE inventory
    SET quantity_reserved = quantity_reserved + p_quantity
    WHERE variant_id = p_variant_id;
END;
$$;

COMMENT ON FUNCTION fn_reserve_inventory(BIGINT, INT) IS
    'Acquires FOR UPDATE lock on inventory row, validates available stock, '
    'then increments quantity_reserved. Call inside an open transaction before creating order. '
    'Error codes: P0002 = inventory not found, P0003 = insufficient stock.';

-- Deduct stock when order is confirmed/delivered (called after fn_reserve_inventory)
CREATE OR REPLACE FUNCTION fn_deduct_inventory(
    p_variant_id BIGINT,
    p_quantity   INT
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    PERFORM id FROM inventory WHERE variant_id = p_variant_id FOR UPDATE;

    UPDATE inventory
    SET quantity_on_hand  = quantity_on_hand  - p_quantity,
        quantity_reserved = quantity_reserved - p_quantity
    WHERE variant_id = p_variant_id;

    -- The CHECK constraints (quantity_on_hand >= 0, quantity_reserved >= 0) act as
    -- the final guard. An exception here indicates a reservation accounting bug.
END;
$$;

COMMENT ON FUNCTION fn_deduct_inventory(BIGINT, INT) IS
    'FOR UPDATE lock + atomic deduction of both quantity_on_hand and quantity_reserved. '
    'Call on order confirmation/fulfilment. DB CHECK constraints guard against negative values.';

-- Release reservation when order is cancelled
CREATE OR REPLACE FUNCTION fn_release_inventory(
    p_variant_id BIGINT,
    p_quantity   INT
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    PERFORM id FROM inventory WHERE variant_id = p_variant_id FOR UPDATE;

    UPDATE inventory
    SET quantity_reserved = quantity_reserved - p_quantity
    WHERE variant_id = p_variant_id;
END;
$$;

COMMENT ON FUNCTION fn_release_inventory(BIGINT, INT) IS
    'FOR UPDATE lock + atomic decrement of quantity_reserved on order cancellation. '
    'quantity_on_hand is NOT changed (stock was never physically deducted on reservation).';

-- ===========================================================================
-- 6. MULTI-ITEM CHECKOUT DEADLOCK-FREE BATCH RESERVATION
-- Locks variant IDs in strict ascending order (ORDER BY variant_id ASC FOR UPDATE)
-- to eliminate transaction deadlock risk (ERRCODE 40P01) across concurrent checkouts.
-- ===========================================================================
CREATE OR REPLACE FUNCTION fn_reserve_inventory_batch(
    p_variant_ids BIGINT[],
    p_quantities  INT[]
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_len           INT;
    v_i             INT;
    v_variant_id    BIGINT;
    v_qty           INT;
    v_on_hand       INT;
    v_reserved      INT;
    v_available     INT;
    v_allow_back    BOOLEAN;
BEGIN
    v_len := array_length(p_variant_ids, 1);
    IF v_len IS NULL OR v_len = 0 THEN
        RETURN;
    END IF;

    IF v_len <> array_length(p_quantities, 1) THEN
        RAISE EXCEPTION 'Variant IDs array length (%) does not match quantities array length (%)',
            v_len, array_length(p_quantities, 1)
            USING ERRCODE = 'P0004';
    END IF;

    -- Lock rows in strict ascending order by variant_id to prevent deadlocks
    PERFORM id
    FROM inventory
    WHERE variant_id = ANY(p_variant_ids)
    ORDER BY variant_id ASC
    FOR UPDATE;

    FOR v_i IN 1..v_len LOOP
        v_variant_id := p_variant_ids[v_i];
        v_qty        := p_quantities[v_i];

        SELECT quantity_on_hand, quantity_reserved, quantity_available, allow_backorder
        INTO v_on_hand, v_reserved, v_available, v_allow_back
        FROM inventory
        WHERE variant_id = v_variant_id;

        IF v_on_hand IS NULL THEN
            RAISE EXCEPTION 'Inventory record not found for variant_id = %', v_variant_id
                USING ERRCODE = 'P0002';
        END IF;

        IF NOT v_allow_back AND v_available < v_qty THEN
            RAISE EXCEPTION 'Insufficient stock for variant_id = %. Available: %, Requested: %',
                v_variant_id, v_available, v_qty
                USING ERRCODE = 'P0003';
        END IF;

        UPDATE inventory
        SET quantity_reserved = quantity_reserved + v_qty
        WHERE variant_id = v_variant_id;
    END FOR;
END;
$$;

COMMENT ON FUNCTION fn_reserve_inventory_batch(BIGINT[], INT[]) IS
    'Safely reserves inventory for multi-item checkouts. Locks variant IDs in strict '
    'ascending order (ORDER BY variant_id ASC FOR UPDATE) to eliminate deadlock risk.';

-- ===========================================================================
-- 7. AUTOMATED VARIANT PRICE EDIT AUDIT TRIGGER
-- Auto-inserts audit_logs records whenever a variant price is modified.
-- ===========================================================================
CREATE OR REPLACE FUNCTION fn_audit_variant_price_change()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.price <> NEW.price OR (OLD.compare_at_price IS DISTINCT FROM NEW.compare_at_price) THEN
        INSERT INTO audit_logs (
            entity_type,
            entity_id,
            action,
            actor_id,
            actor_type,
            old_values,
            new_values,
            created_at
        ) VALUES (
            'product_variants',
            NEW.id,
            'UPDATE',
            NULL,
            'system',
            jsonb_build_object(
                'price', OLD.price,
                'compare_at_price', OLD.compare_at_price,
                'sku', OLD.sku
            ),
            jsonb_build_object(
                'price', NEW.price,
                'compare_at_price', NEW.compare_at_price,
                'sku', NEW.sku
            ),
            now()
        );
    END IF;
    RETURN NEW;
END;
$$;

COMMENT ON FUNCTION fn_audit_variant_price_change() IS
    'Automatically logs variant price modifications to audit_logs.';

DROP TRIGGER IF EXISTS trg_audit_variant_price ON product_variants;
CREATE TRIGGER trg_audit_variant_price
    AFTER UPDATE OF price, compare_at_price ON product_variants
    FOR EACH ROW EXECUTE FUNCTION fn_audit_variant_price_change();

COMMIT;
