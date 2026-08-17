# Complete Database Entity Relationship Diagram (ERD)

> **System**: Single-Vendor E-Commerce Platform (`commerce-single-vendor`)  
> **Database Engine**: PostgreSQL 14+  
> **Status**: Production-Ready Schema (Refactored Migrations `001_extensions_enums.sql` – `021_seed_data.sql`)  

---

## 📊 Visual Entity Relationship Diagram (Mermaid)

```mermaid
erDiagram

    %% -------------------------------------------------------------------------
    %% IDENTITY & AUTH DOMAIN
    %% -------------------------------------------------------------------------
    roles {
        bigint id PK
        varchar name UK
        text description
    }

    permissions {
        bigint id PK
        varchar code UK
        text description
    }

    role_permissions {
        bigint role_id PK, FK
        bigint permission_id PK, FK
    }

    users {
        bigint id PK
        uuid public_id UK
        citext email UK
        varchar phone
        text password_hash
        bigint role_id FK
        boolean is_active
        boolean is_email_verified
        timestamptz last_login_at
        timestamptz deleted_at
    }

    sessions {
        bigint id PK
        bigint user_id FK
        text token_hash UK
        inet ip_address
        timestamptz expires_at
        timestamptz revoked_at
    }

    customer_profiles {
        bigint id PK
        bigint user_id UK, FK
        varchar first_name
        varchar last_name
        date date_of_birth
        jsonb preferences
    }

    addresses {
        bigint id PK
        bigint user_id FK
        varchar label
        varchar recipient_name
        text line1
        varchar city
        char country_code
        boolean is_default
        timestamptz deleted_at
    }

    %% -------------------------------------------------------------------------
    %% CATALOG & CATEGORIES DOMAIN
    %% -------------------------------------------------------------------------
    categories {
        bigint id PK
        bigint parent_id FK
        varchar slug UK
        varchar name
        ltree path UK
        smallint depth
        boolean is_active
    }

    products {
        bigint id PK
        uuid public_id UK
        bigint category_id FK
        varchar slug UK
        varchar name
        varchar brand
        text_array tags
        jsonb media
        jsonb specifications
        varchar status
        tsvector search_vector
        timestamptz deleted_at
    }

    product_variants {
        bigint id PK
        bigint product_id FK
        varchar sku UK
        varchar name
        numeric price
        numeric compare_at_price
        numeric cost_price
        jsonb attributes
        jsonb media
        boolean is_active
        timestamptz deleted_at
    }

    attribute_definitions {
        bigint id PK
        varchar name UK
        varchar display_name
        varchar type
        boolean is_filterable
    }

    %% -------------------------------------------------------------------------
    %% INVENTORY DOMAIN
    %% -------------------------------------------------------------------------
    inventory {
        bigint id PK
        bigint variant_id UK, FK
        int quantity_on_hand
        int quantity_reserved
        int quantity_available GENERATED
        int reorder_point
        boolean allow_backorder
    }

    inventory_movements {
        bigint id PK
        bigint variant_id FK
        bigint order_id
        varchar movement_type
        int quantity_delta
        int quantity_after
        timestamptz created_at PK
    }

    %% -------------------------------------------------------------------------
    %% CART DOMAIN
    %% -------------------------------------------------------------------------
    carts {
        bigint id PK
        bigint user_id UK, FK
        varchar coupon_code
        timestamptz expires_at
    }

    cart_items {
        bigint id PK
        bigint cart_id FK
        bigint variant_id FK
        int quantity
    }

    %% -------------------------------------------------------------------------
    %% ORDERS DOMAIN (PARTITIONED BY PLACED_AT)
    %% -------------------------------------------------------------------------
    orders {
        bigint id PK
        uuid public_id
        bigint user_id FK
        order_status_enum status
        numeric subtotal
        numeric discount_amount
        numeric shipping_amount
        numeric tax_amount
        numeric total_amount
        char currency
        jsonb shipping_address
        jsonb billing_address
        timestamptz placed_at PK
    }

    order_public_ids {
        uuid public_id PK
        bigint order_id
        timestamptz placed_at
    }

    order_items {
        bigint id PK
        bigint order_id FK
        timestamptz order_placed_at FK
        bigint variant_id FK
        jsonb product_snapshot
        varchar sku
        int quantity
        numeric unit_price
        numeric total_price
    }

    order_events {
        bigint id PK
        bigint order_id FK
        timestamptz order_placed_at FK
        order_status_enum from_status
        order_status_enum to_status
        bigint triggered_by FK
        timestamptz created_at PK
    }

    %% -------------------------------------------------------------------------
    %% SHIPPING DOMAIN
    %% -------------------------------------------------------------------------
    shipping_methods {
        bigint id PK
        varchar name
        varchar carrier
        numeric base_rate
        boolean is_active
    }

    shipments {
        bigint id PK
        bigint order_id FK
        timestamptz order_placed_at FK
        bigint shipping_method_id FK
        varchar tracking_number
        varchar carrier_name
        varchar status
    }

    %% -------------------------------------------------------------------------
    %% PAYMENTS & INSTALLMENTS DOMAIN
    %% -------------------------------------------------------------------------
    payment_gateways {
        bigint id PK
        varchar code UK
        varchar name
        boolean supports_installments
        jsonb config
    }

    payments {
        bigint id PK
        uuid public_id UK
        bigint order_id FK, UK
        timestamptz order_placed_at FK
        bigint gateway_id FK
        varchar payment_method
        numeric amount
        payment_status_enum status
        varchar idempotency_key UK
    }

    payment_attempts {
        bigint id PK
        bigint payment_id FK
        smallint attempt_number
        varchar gateway_transaction_id
        numeric amount
        varchar status
    }

    payment_transactions {
        bigint id PK
        bigint payment_id FK
        bigint attempt_id FK
        varchar transaction_type
        varchar gateway_transaction_id UK
        numeric amount
        timestamptz settled_at
    }

    payment_webhook_events {
        bigint id PK
        bigint gateway_id FK
        varchar event_type
        varchar gateway_event_id UK
        jsonb payload
        boolean processed
    }

    installment_plans {
        bigint id PK
        bigint payment_id UK, FK
        varchar gateway_plan_id
        smallint number_of_installments
        numeric installment_amount
        varchar status
    }

    installments {
        bigint id PK
        bigint plan_id FK
        smallint installment_number
        numeric amount
        date due_date
        timestamptz paid_at
        varchar status
    }

    refunds {
        bigint id PK
        bigint payment_id FK
        bigint transaction_id FK
        numeric amount
        varchar gateway_refund_id UK
        varchar status
        bigint initiated_by FK
    }

    %% -------------------------------------------------------------------------
    %% PROMOTIONS & REVIEWS DOMAIN
    %% -------------------------------------------------------------------------
    coupons {
        bigint id PK
        citext code UK
        varchar discount_type
        numeric discount_value
        numeric min_order_amount
        int max_uses
        int used_count
        int per_user_limit
        boolean is_active
    }

    coupon_usages {
        bigint id PK
        bigint coupon_id FK
        bigint user_id FK
        bigint order_id
    }

    product_reviews {
        bigint id PK
        bigint product_id FK
        bigint user_id FK
        bigint order_item_id FK
        smallint rating
        text body
        boolean is_approved
    }

    notifications {
        bigint id PK
        bigint user_id FK
        varchar type
        varchar channel
        timestamptz sent_at
        timestamptz read_at
    }

    audit_logs {
        bigint id PK
        varchar entity_type
        bigint entity_id
        varchar action
        bigint actor_id
        jsonb old_values
        jsonb new_values
        timestamptz created_at PK
    }

    %% -------------------------------------------------------------------------
    %% RELATIONSHIP MAPPINGS
    %% -------------------------------------------------------------------------

    roles ||--o{ users : "assigns"
    roles ||--o{ role_permissions : "contains"
    permissions ||--o{ role_permissions : "granted_in"

    users ||--|| customer_profiles : "has"
    users ||--o{ addresses : "owns"
    users ||--o{ sessions : "creates"
    users ||--o{ orders : "places"
    users ||--|| carts : "owns"
    users ||--o{ product_reviews : "writes"
    users ||--o{ notifications : "receives"
    users ||--o{ coupon_usages : "redeems"

    categories ||--o{ categories : "parent_of"
    categories ||--o{ products : "contains"

    products ||--o{ product_variants : "has_variants"
    products ||--o{ product_reviews : "receives_reviews"

    product_variants ||--|| inventory : "manages_stock"
    product_variants ||--o{ inventory_movements : "tracks_movements"
    product_variants ||--o{ cart_items : "added_to"
    product_variants ||--o{ order_items : "ordered_as"

    carts ||--o{ cart_items : "contains"

    orders ||--|| order_public_ids : "guarantees_global_uuid"
    orders ||--o{ order_items : "contains"
    orders ||--o{ order_events : "logs_lifecycle"
    orders ||--o{ shipments : "dispatched_via"
    orders ||--|| payments : "requires_payment"

    shipping_methods ||--o{ shipments : "used_by"

    payment_gateways ||--o{ payments : "processes"
    payment_gateways ||--o{ payment_webhook_events : "emits"

    payments ||--o{ payment_attempts : "attempts"
    payments ||--o{ payment_transactions : "settles"
    payments ||--|| installment_plans : "schedules_installments"
    payments ||--o{ refunds : "refunded_by"

    payment_attempts ||--o| payment_transactions : "results_in"
    installment_plans ||--o{ installments : "contains_payments"

    coupons ||--o{ coupon_usages : "tracked_by"
    order_items ||--o| product_reviews : "verifies_purchase"
```

---

## 📌 Domain Breakdown & Structural Highlights

### 1. Identity & Auth Domain
- **`roles` ↔ `permissions`**: Many-to-Many via `role_permissions`.
- **`users` ↔ `customer_profiles`**: Strict 1:1 relationship (`customer_profiles.user_id UNIQUE FK`).
- **`users` ↔ `addresses`**: 1:Many relationship (`addresses.user_id FK`). At most one default address enforced via partial unique index `idx_addresses_one_default_per_user`.

### 2. Catalog & Inventory Domain
- **`categories`**: Self-referential taxonomy using PostgreSQL `ltree` extension for $O(\log N)$ subtree queries. Single category per product confirmed (`products.category_id FK`).
- **`products` ↔ `product_variants`**: 1:Many. Every product has at least one purchasable SKU variant.
- **`product_variants` ↔ `inventory`**: Strict 1:1 (`inventory.variant_id UNIQUE FK`). Stock levels monitored with `quantity_available` as a `GENERATED ALWAYS STORED` column.
- **Concurrency Guard**: Multi-item stock reservation is serialized using `fn_reserve_inventory_batch()` with `ORDER BY variant_id ASC FOR UPDATE`.

### 3. Order & Partitioning Domain
- **`orders`**: RANGE-partitioned monthly by `placed_at`. Composite PK: `(id, placed_at)`.
- **`order_public_ids`**: Global lookup table (`public_id UUID PRIMARY KEY`) with BEFORE INSERT trigger to enforce global UUID uniqueness across all monthly partitions.
- **`order_items` & `order_events`**: Child tables carry `order_placed_at` and connect via composite FK `(order_id, order_placed_at) REFERENCES orders(id, placed_at)`.

### 4. Payments, Installments & Gateways Domain
- **`payments`**: Canonical payment intent (1:1 with order). Idempotency protected via `idempotency_key UNIQUE`.
- **`payment_gateways`**: Seeded with **Tabby** (4 installments) and **Tamara** (3 or 6 installments).
- **`installment_plans` ↔ `installments`**: 1:1 plan per payment (`payment_method = 'installment'`), 1:Many scheduled installment payments.
- **`payment_webhook_events`**: Deduplicated via `gateway_event_id UNIQUE` with `INSERT ... ON CONFLICT DO NOTHING`.

---

## 🛡️ Key Constraints & Indexing Summary

| Entity | Primary Key | Key Indexes & Constraints |
|--------|------------|---------------------------|
| `users` | `id` (BIGSERIAL) | `email CITEXT UNIQUE`, `idx_users_active_email` (Partial) |
| `categories` | `id` (BIGSERIAL) | `slug UNIQUE`, `path LTREE UNIQUE`, `idx_categories_path_gist` (GiST) |
| `products` | `id` (BIGSERIAL) | `slug UNIQUE`, `idx_products_category_cover` (Covering), `idx_products_fts` (GIN), `idx_products_specifications` (GIN) |
| `product_variants` | `id` (BIGSERIAL) | `sku UNIQUE`, `idx_variants_active_by_product` (Partial), `deleted_at TIMESTAMPTZ` (Soft Delete) |
| `inventory` | `id` (BIGSERIAL) | `variant_id UNIQUE FK`, `chk_inventory_reserved_lte_onhand` (Backorder Guard) |
| `orders` | `(id, placed_at)` | `placed_at` (Partition Key), `idx_orders_active` (Partial), `idx_orders_placed_at_brin` (BRIN) |
| `order_public_ids` | `public_id` (UUID) | Global PK enforcing UUID uniqueness across all order partitions |
| `payments` | `id` (BIGSERIAL) | `order_id UNIQUE FK`, `idempotency_key UNIQUE` |
| `audit_logs` | `(id, created_at)` | `created_at` (Partition Key), `idx_audit_brin_created` (BRIN), `idx_audit_new_values_gin` (GIN) |
