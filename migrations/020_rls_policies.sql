-- =============================================================================
-- Migration 020 : Row Level Security (RLS) — Phase 1 Ready
-- Project       : commerce-single-vendor
-- Depends on    : All prior migrations
-- Status        : RLS is ENABLED on tables but permissive bypass policies are
--                 installed so behaviour is unchanged in Phase 1.
--
-- HOW TO ACTIVATE (Phase 3):
--   1. Create a dedicated PostgreSQL role for the application service:
--        CREATE ROLE app_service LOGIN PASSWORD '...';
--        CREATE ROLE app_customer LOGIN PASSWORD '...';
--   2. Drop the bypass policies below.
--   3. Uncomment and activate the restrictive policies documented in this file.
--   4. Set the GUC variable before each request:
--        SET LOCAL app.current_user_id = '<user_id>';
--        SET LOCAL app.current_role    = '<role>';
--
-- DESIGN DECISION:
--   Single-vendor system does NOT require RLS for isolation today.
--   RLS is prepared here so that adding multi-tenant isolation in future
--   requires only: drop bypass policies + activate restrictive policies.
--   No schema changes needed.
-- =============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- Enable RLS on all tables that will eventually need row-level isolation.
-- ENABLING RLS does NOT change behaviour while a bypass policy exists.
-- ---------------------------------------------------------------------------
ALTER TABLE users               ENABLE ROW LEVEL SECURITY;
ALTER TABLE customer_profiles   ENABLE ROW LEVEL SECURITY;
ALTER TABLE addresses           ENABLE ROW LEVEL SECURITY;
ALTER TABLE orders              ENABLE ROW LEVEL SECURITY;
ALTER TABLE order_items         ENABLE ROW LEVEL SECURITY;
ALTER TABLE payments            ENABLE ROW LEVEL SECURITY;
ALTER TABLE installment_plans   ENABLE ROW LEVEL SECURITY;
ALTER TABLE installments        ENABLE ROW LEVEL SECURITY;
ALTER TABLE refunds             ENABLE ROW LEVEL SECURITY;
ALTER TABLE product_reviews     ENABLE ROW LEVEL SECURITY;
ALTER TABLE notifications       ENABLE ROW LEVEL SECURITY;
ALTER TABLE cart_items          ENABLE ROW LEVEL SECURITY;
ALTER TABLE sessions            ENABLE ROW LEVEL SECURITY;
ALTER TABLE coupon_usages       ENABLE ROW LEVEL SECURITY;

-- ---------------------------------------------------------------------------
-- BYPASS POLICIES (Phase 1)
-- These "allow all" policies ensure current application behaviour is unchanged.
-- The application connects as a superuser or a role with BYPASSRLS privilege.
-- Remove these and activate restrictive policies in Phase 3.
-- ---------------------------------------------------------------------------
CREATE POLICY rls_bypass_users             ON users             USING (true);
CREATE POLICY rls_bypass_profiles         ON customer_profiles  USING (true);
CREATE POLICY rls_bypass_addresses        ON addresses          USING (true);
CREATE POLICY rls_bypass_orders           ON orders             USING (true);
CREATE POLICY rls_bypass_order_items      ON order_items        USING (true);
CREATE POLICY rls_bypass_payments         ON payments           USING (true);
CREATE POLICY rls_bypass_installment_plans ON installment_plans USING (true);
CREATE POLICY rls_bypass_installments     ON installments       USING (true);
CREATE POLICY rls_bypass_refunds          ON refunds            USING (true);
CREATE POLICY rls_bypass_reviews          ON product_reviews    USING (true);
CREATE POLICY rls_bypass_notifications    ON notifications      USING (true);
CREATE POLICY rls_bypass_cart_items       ON cart_items         USING (true);
CREATE POLICY rls_bypass_sessions         ON sessions           USING (true);
CREATE POLICY rls_bypass_coupon_usages    ON coupon_usages      USING (true);

-- ---------------------------------------------------------------------------
-- PHASE 3 RESTRICTIVE POLICIES (reference — commented out)
-- Uncomment and adapt when activating multi-tenant or customer-scoped isolation.
-- Requires: SET LOCAL app.current_user_id = '<id>' before each request.
-- ---------------------------------------------------------------------------

/*
-- Customer can only see their own orders
CREATE POLICY orders_customer_isolation ON orders
    AS RESTRICTIVE
    FOR ALL
    USING (user_id = current_setting('app.current_user_id', true)::BIGINT
           OR current_setting('app.current_role', true) IN ('admin', 'staff'));

-- Customer can only see their own addresses
CREATE POLICY addresses_customer_isolation ON addresses
    AS RESTRICTIVE
    FOR ALL
    USING (user_id = current_setting('app.current_user_id', true)::BIGINT
           OR current_setting('app.current_role', true) IN ('admin', 'staff'));

-- Customer can only see their own notifications
CREATE POLICY notifications_customer_isolation ON notifications
    AS RESTRICTIVE
    FOR ALL
    USING (user_id = current_setting('app.current_user_id', true)::BIGINT
           OR current_setting('app.current_role', true) IN ('admin', 'staff'));

-- Customer can only read their own payments
CREATE POLICY payments_customer_read ON payments
    AS RESTRICTIVE
    FOR SELECT
    USING (order_id IN (
        SELECT id FROM orders
         WHERE user_id = current_setting('app.current_user_id', true)::BIGINT
    ) OR current_setting('app.current_role', true) IN ('admin', 'staff'));

-- Customer can only see their own reviews
CREATE POLICY reviews_customer_isolation ON product_reviews
    AS RESTRICTIVE
    FOR ALL
    USING (user_id = current_setting('app.current_user_id', true)::BIGINT
           OR is_approved = TRUE
           OR current_setting('app.current_role', true) IN ('admin', 'staff'));
*/

COMMIT;
