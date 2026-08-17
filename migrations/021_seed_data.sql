-- =============================================================================
-- Migration 021 : Seed Data
-- Project       : commerce-single-vendor
-- Depends on    : All prior migrations
-- Contents      :
--   1. Roles          — admin, staff, customer
--   2. Permissions    — granular RBAC permission codes
--   3. Role→Permission assignments
--   4. Shipping Methods — Standard, Express
--
-- NOTE: payment_gateways seed data (Tabby, Tamara) is in 010_payment_gateways.sql
--       because that migration owns the table definition.
-- =============================================================================

BEGIN;

-- ===========================================================================
-- 1. ROLES
-- ===========================================================================
INSERT INTO roles (name, description) VALUES
    ('admin',    'Full system access: products, orders, users, reports, settings'),
    ('staff',    'Operational access: process orders, manage inventory, view reports'),
    ('customer', 'Self-service access: own orders, own profile, own addresses')
ON CONFLICT (name) DO NOTHING;

-- ===========================================================================
-- 2. PERMISSIONS
-- Dot-notation: resource.action
-- ===========================================================================
INSERT INTO permissions (code, description) VALUES
    -- User management
    ('users.view',              'View user list and profiles'),
    ('users.create',            'Create new user accounts'),
    ('users.edit',              'Edit existing user accounts'),
    ('users.delete',            'Soft-delete user accounts'),
    ('users.impersonate',       'Login as another user (admin only)'),

    -- Product catalog
    ('products.view',           'View all products including drafts'),
    ('products.create',         'Create new products'),
    ('products.edit',           'Edit products, variants, and media'),
    ('products.delete',         'Soft-delete products'),
    ('products.publish',        'Change product status to published/archived'),

    -- Categories
    ('categories.view',         'View category tree'),
    ('categories.manage',       'Create, edit, and reorder categories'),

    -- Inventory
    ('inventory.view',          'View stock levels'),
    ('inventory.adjust',        'Make manual inventory adjustments'),
    ('inventory.reports',       'Export inventory reports'),

    -- Orders
    ('orders.view',             'View all orders'),
    ('orders.process',          'Update order status (confirm, ship, deliver)'),
    ('orders.cancel',           'Cancel orders'),
    ('orders.export',           'Export order data'),

    -- Payments
    ('payments.view',           'View payment records and transactions'),
    ('payments.refund',         'Initiate refunds'),
    ('payments.reconcile',      'Access reconciliation reports'),

    -- Reviews
    ('reviews.view',            'View all reviews including unapproved'),
    ('reviews.approve',         'Approve or reject customer reviews'),
    ('reviews.delete',          'Delete reviews'),

    -- Promotions
    ('coupons.view',            'View coupon codes'),
    ('coupons.manage',          'Create, edit, deactivate coupons'),

    -- Reports & analytics
    ('reports.sales',           'Access daily and monthly sales reports'),
    ('reports.products',        'Access product performance reports'),
    ('reports.inventory',       'Access inventory reports'),
    ('reports.customers',       'Access customer analytics'),

    -- System / settings
    ('settings.view',           'View system configuration'),
    ('settings.manage',         'Edit gateway config, shipping methods'),
    ('audit.view',              'Read audit log entries'),

    -- Customer self-service (scoped to own data)
    ('self.orders.view',        'Customer: view own orders'),
    ('self.profile.edit',       'Customer: edit own profile'),
    ('self.addresses.manage',   'Customer: manage own addresses'),
    ('self.reviews.create',     'Customer: write product reviews')
ON CONFLICT (code) DO NOTHING;

-- ===========================================================================
-- 3. ROLE → PERMISSION ASSIGNMENTS
-- ===========================================================================

-- admin: ALL permissions
INSERT INTO role_permissions (role_id, permission_id)
SELECT
    r.id,
    p.id
FROM roles r
CROSS JOIN permissions p
WHERE r.name = 'admin'
ON CONFLICT DO NOTHING;

-- staff: operational permissions (no user management, no system settings)
INSERT INTO role_permissions (role_id, permission_id)
SELECT r.id, p.id
FROM roles r
JOIN permissions p ON p.code IN (
    'products.view', 'products.create', 'products.edit', 'products.publish',
    'categories.view', 'categories.manage',
    'inventory.view', 'inventory.adjust', 'inventory.reports',
    'orders.view', 'orders.process', 'orders.cancel', 'orders.export',
    'payments.view', 'payments.reconcile',
    'reviews.view', 'reviews.approve', 'reviews.delete',
    'coupons.view', 'coupons.manage',
    'reports.sales', 'reports.products', 'reports.inventory'
)
WHERE r.name = 'staff'
ON CONFLICT DO NOTHING;

-- customer: only self-service permissions
INSERT INTO role_permissions (role_id, permission_id)
SELECT r.id, p.id
FROM roles r
JOIN permissions p ON p.code IN (
    'self.orders.view',
    'self.profile.edit',
    'self.addresses.manage',
    'self.reviews.create'
)
WHERE r.name = 'customer'
ON CONFLICT DO NOTHING;

-- ===========================================================================
-- 4. SHIPPING METHODS
-- ===========================================================================
INSERT INTO shipping_methods (name, carrier, estimated_days_min, estimated_days_max, base_rate, is_active)
VALUES
    ('Standard Shipping',   NULL,    3, 5, 15.00, TRUE),
    ('Express Shipping',    NULL,    1, 2, 35.00, TRUE),
    ('Same-Day Delivery',   NULL,    0, 0, 60.00, TRUE),
    ('Free Shipping',       NULL,    5, 7,  0.00, FALSE) -- Inactive until a free-shipping promotion is configured
ON CONFLICT DO NOTHING;

-- ===========================================================================
-- CONFIRMATION
-- ===========================================================================
DO $$
DECLARE
    v_roles        INT;
    v_permissions  INT;
    v_rp           INT;
    v_gateways     INT;
    v_shipping     INT;
BEGIN
    SELECT COUNT(*) INTO v_roles       FROM roles;
    SELECT COUNT(*) INTO v_permissions FROM permissions;
    SELECT COUNT(*) INTO v_rp          FROM role_permissions;
    SELECT COUNT(*) INTO v_gateways    FROM payment_gateways;
    SELECT COUNT(*) INTO v_shipping    FROM shipping_methods;

    RAISE NOTICE '========================================';
    RAISE NOTICE 'Seed data summary:';
    RAISE NOTICE '  roles              : %', v_roles;
    RAISE NOTICE '  permissions        : %', v_permissions;
    RAISE NOTICE '  role_permissions   : %', v_rp;
    RAISE NOTICE '  payment_gateways   : % (seeded in 010)', v_gateways;
    RAISE NOTICE '  shipping_methods   : %', v_shipping;
    RAISE NOTICE '========================================';
END;
$$;

COMMIT;
