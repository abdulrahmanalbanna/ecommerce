# PostgreSQL Migration Review — commerce-single-vendor

**Reviewer:** Senior PostgreSQL DBA  
**Date:** 2026-08-26  
**PostgreSQL Version:** 14+ (stated requirement)  
**Total Migrations:** 21 files (001–021)  
**Total Tables:** ~45+ (including partitions, materialized views, lookup tables)

---

## 1. Executive Summary

This is a **well-architected** e-commerce schema for a single-vendor platform targeting the Saudi market (SAR currency, Tabby/Tamara payment gateways). The migrations demonstrate strong PostgreSQL expertise: partitioning for high-volume tables, partial indexes, composite keys for partitioned FKs, BRIN indexes, advisory locking for concurrency, deferred constraint triggers, and comprehensive RLS preparation.

**Overall Grade: B+** — Production-ready with the caveats noted below.

---

## 2. Migration Order & Dependency Integrity

| # | Migration | Depends On | Status |
|---|-----------|-----------|--------|
| 001 | Extensions & Enums | — | OK |
| 002 | Identity & Auth | 001 | OK |
| 003 | Customer Profiles & Addresses | 002 | OK |
| 004 | Categories | 001 | OK |
| 005 | Products, Attributes, Variants | 004, 001 | OK |
| 006 | Inventory & Stock | 005 | OK |
| 007 | Shopping Cart | 005, 002 | OK |
| 008 | Orders, Items, Events | 002, 001, 005 | OK |
| 009 | Shipping | 008 | OK |
| 010 | Payment Gateways | 001 | OK |
| 011 | Payments | 008, 010, 001 | OK |
| 012 | Installments & Refunds | 011, 002 | OK |
| 013 | Promotions (Coupons) | 002, 008, 001 | OK |
| 014 | Product Reviews | 005, 002, 008 | OK |
| 015 | Notifications | 002 | OK |
| 016 | Audit Logs | 002 | OK |
| 017 | Supplemental Indexes | All prior | OK |
| 018 | Functions & Triggers | All prior | OK |
| 019 | Materialized Views | All prior | OK |
| 020 | RLS Policies | All prior | OK |
| 021 | Seed Data | All prior | OK |

**Verdict:** Dependency chain is clean and logically ordered. No circular dependencies detected.

---

## 3. Per-Migration Detailed Review

### 001 — Extensions & Enums

**Strengths:**
- Extensions installed idempotently (`IF NOT EXISTS`).
- Enum design separates order lifecycle from payment lifecycle — correct domain modeling.
- WARNING comment about `ALTER TYPE ... ADD VALUE` not being transactional is critical and well-documented.

**Issues:**

| Severity | Issue | Location |
|----------|-------|----------|
| **CRITICAL** | `pg_stat_statements` requires `shared_preload_libraries` in `postgresql.conf` AND a server restart. If the extension was never loaded, `CREATE EXTENSION IF NOT EXISTS pg_stat_statements` will fail and **roll back the entire transaction** (enums won't be created). This blocks all downstream migrations. | `001_extensions_enums.sql:38` |
| WARNING | No `ENUM` for `payment_attempts.status` or `installments.status` — these are VARCHAR CHECK columns. Not necessarily wrong (flexibility), but inconsistent with the enum pattern used for order/payment status. | Multiple files |

**Recommendation:**
- Option A: Split `pg_stat_statements` into a separate non-transactional step (outside `BEGIN/COMMIT`), or make the migration run each extension in its own `DO` block so failure of one doesn't kill the whole transaction.
- Option B: Document that `pg_stat_statements` must be pre-installed by the DBA before running any migrations.

---

### 002 — Identity & Auth

**Strengths:**
- `CITEXT` for email — avoids case-sensitivity bugs.
- Soft delete pattern (`deleted_at`) with `ON DELETE RESTRICT` on `role_id` — correct.
- Partial index `idx_users_active_email` for the login path — excellent.
- `token_hash` instead of raw tokens — PCI/privacy-conscious.

**Issues:**

| Severity | Issue | Location |
|----------|-------|----------|
| WARNING | `users.phone` has no UNIQUE constraint. If phone-based auth is planned, duplicate phone numbers would cause silent auth failures. | `002_identity_auth.sql:68` |
| INFO | `sessions.user_id` has `ON DELETE CASCADE`. When a user is soft-deleted, their sessions remain. When eventually hard-deleted (if ever), sessions cascade — this is correct but should be documented. | `002_identity_auth.sql:103` |
| INFO | No index on `sessions.expires_at` alone (for cleanup). Index in 017 covers this. | — |

---

### 003 — Customer Profiles & Addresses

**Strengths:**
- 1:1 relationship enforced at DB level via `UNIQUE` on `user_id`.
- Partial unique index `idx_addresses_one_default_per_user` — elegant solution.
- Phase 2 PostGIS placeholder is well-documented.

**Issues:**

| Severity | Issue | Location |
|----------|-------|----------|
| WARNING | `addresses` table has no soft-delete column (`deleted_at`), yet the table comment says "Soft-deleted to preserve history referenced by order snapshots." The comment is misleading — there's no soft-delete mechanism here. If an address is hard-deleted via `ON DELETE CASCADE` from `users`, order snapshots with that address's data would still be valid (they store JSONB snapshots), but the address itself would be gone. | `003_customers_addresses.sql:66` |
| INFO | `gender` is `VARCHAR(20)` with no CHECK constraint — any value accepted. Consider an enum or CHECK if the application needs normalization. | `003_customers_addresses.sql:24` |

---

### 004 — Categories

**Strengths:**
- `ltree` extension usage is excellent — avoids recursive CTEs for hierarchy traversal.
- Path/depth maintenance via BEFORE + AFTER trigger pair — correct approach.
- Cycle detection in `fn_maintain_category_path()` — prevents infinite loops.
- Slug CHECK constraint prevents ltree label collisions.

**Issues:**

| Severity | Issue | Location |
|----------|-------|----------|
| **WARNING** | `fn_cascade_category_path()` (AFTER trigger) performs a self-join UPDATE on all descendants. For deeply nested or wide category trees, this could lock many rows. Consider whether a deferred trigger or application-level batch update would be safer at scale. | `004_categories.sql:151-194` |
| WARNING | No trigger to cascade `is_active` to descendants. Deactivating a parent category leaves children "active" — potentially exposing hidden subcategories via direct URL. Application logic must handle this, or a cascading trigger should be added. | — |
| INFO | `depth` column is redundant with `nlevel(path)` but is a valid denormalization choice for performance. Documented well. | — |

---

### 005 — Products, Attributes, Variants

**Strengths:**
- Extremely thorough variant attribute validation system with JSONB CHECK validators.
- Product-scoped attribute configuration (`product_attribute_definitions`) — flexible and well-normalized.
- Deterministic advisory locking protocol (`fn_lock_product_ids`, `fn_lock_attribute_ids`) prevents deadlocks.
- Deferred constraint triggers for sellability checks — allows product + variant creation in one transaction.
- Soft-delete blocking (`fn_block_hard_delete`, `fn_block_truncate`) — prevents accidental data loss.
- Custom SQLSTATE codes (P0006–P0011) for application-level error handling.

**Issues:**

| Severity | Issue | Location |
|----------|-------|----------|
| WARNING | `product_variants.price` is `NUMERIC(12,2)` — only 2 decimal places. If the system ever needs fractional-halala pricing (1/1000 SAR), this would need migration. Current behavior (2 decimal places = fils) is standard for SAR, but worth noting. | `005_products_attributes_variants.sql:449` |
| WARNING | `fn_validate_variant_attributes()` is a large PL/pgSQL function (~190 lines) that runs on every variant INSERT/UPDATE. Under high-concurrency catalog updates, this could become a bottleneck. Consider caching validation results or offloading to application-level validation for non-required attributes. | `005_products_attributes_variants.sql:962-1157` |
| WARNING | `fn_chk_tags()` uses a LOOP + `unnest()` pattern. For large tag arrays, this is O(n^2) due to the duplicate check via `count(*), count(DISTINCT tag)`. For typical e-commerce tag arrays (<20 items), this is fine. | `005_products_attributes_variants.sql:208-242` |
| INFO | `specifications` JSONB uses `fn_chk_flat_json_object()` which rejects nested objects. This is a valid MVP constraint but limits future flexibility for nested spec sheets. | — |

---

### 006 — Inventory & Stock

**Strengths:**
- `GENERATED ALWAYS AS` for `quantity_available` — guaranteed consistency.
- `SELECT ... FOR UPDATE` pattern for oversell prevention — correct.
- Monthly RANGE partitioning on `inventory_movements` with default partition.
- BRIN index for time-series — optimal choice.

**Issues:**

| Severity | Issue | Location |
|----------|-------|----------|
| **WARNING** | `chk_inventory_reserved_lte_onhand` CHECK constraint fires on every INSERT/UPDATE. For high-volume order placement, this triggers on every inventory row modification. The deferred alternative (`CONSTRAINT TRIGGER`) would be more performant but would sacrifice the immediate guarantee. Current approach is correct for data safety. | `006_inventory.sql:36-37` |
| WARNING | `inventory_movements` has `order_id BIGINT` with a comment "No FK constraint: orders is partitioned." This is a known trade-off but means orphaned movement records are possible if order cleanup is ever implemented. | `006_inventory.sql:77-78` |
| INFO | Partition management covers 2025-2027. After 2027-12-31, rows fall into the default partition. The monitoring query in 016 documents this well. | — |

---

### 007 — Shopping Cart

**Strengths:**
- One cart per user enforced at DB level (`UNIQUE` on `user_id`).
- Simple and clean design — carts are ephemeral by nature.

**Issues:**

| Severity | Issue | Location |
|----------|-------|----------|
| INFO | No cleanup mechanism for expired carts in SQL. The comment mentions `pg_cron` or scheduled jobs, but no migration creates the cleanup function. This should be documented as an operational requirement. | `007_cart.sql:24` |
| INFO | `cart_items.variant_id` uses `ON DELETE CASCADE` from `product_variants`. If a variant is soft-deleted, the cart item remains (correct). If a variant is hard-deleted (blocked by trigger), this path is never hit. | — |

---

### 008 — Orders, Items & Events

**Strengths:**
- Composite PK `(id, placed_at)` required for partitioned table FK — correct.
- `order_public_ids` lookup table for global UUID uniqueness across partitions — clever workaround for PostgreSQL partitioning limitation.
- Monthly partitioning with default partition for 2025-2027.
- Covering index `idx_orders_user_cover` with `INCLUDE` — optimal for order history pages.

**Issues:**

| Severity | Issue | Location |
|----------|-------|----------|
| **WARNING** | `order_events` FK to `orders` uses composite `(order_id, order_placed_at)` but does NOT specify `ON DELETE` behavior. Default is `NO ACTION`. If an order is hard-deleted (blocked, but worth documenting), event orphaning would occur. | `008_orders.sql:210-213` |
| WARNING | `orders.shipping_address` is `JSONB NOT NULL` with no CHECK constraint on structure. Invalid JSONB (e.g., `'[]'` or `'null'`) would be accepted. Consider a CHECK or application-level validation. | `008_orders.sql:36` |
| INFO | `order_items.product_snapshot` is JSONB — a full snapshot at purchase time. This is the correct pattern for immutable order history. | — |

---

### 009 — Shipping

**Strengths:**
- Clean separation between shipping methods (admin-configurable) and shipments (per-order).
- Partial index on `tracking_number` where not null — avoids indexing NULLs.

**Issues:**

| Severity | Issue | Location |
|----------|-------|----------|
| INFO | `shipments.status` is VARCHAR with CHECK. No `ON DELETE` behavior specified for `shipping_method_id` — defaults to `NO ACTION`. If a shipping method is deleted while shipments reference it, the delete would fail. This is the correct behavior (RESTRICT-like), but consider explicit `ON DELETE RESTRICT` for clarity. | `009_shipping.sql:37` |

---

### 010 — Payment Gateways

**Strengths:**
- Seed data for Tabby and Tamara included in the same migration — correct for reference data.
- Config JSONB explicitly documented as non-sensitive — security-conscious.

**Issues:**

| Severity | Issue | Location |
|----------|-------|----------|
| INFO | `config` JSONB has no structural validation. Invalid config (e.g., missing `checkout_url`) would be accepted at DB level. Application must validate. | — |

---

### 011 — Payments

**Strengths:**
- Four-layer separation: payment intent, attempt, transaction, webhook event — excellent domain modeling.
- Idempotency at multiple levels: `idempotency_key`, `gateway_transaction_id`, `gateway_event_id`.
- PCI-DSS compliance by design (no card data storage).

**Issues:**

| Severity | Issue | Location |
|----------|-------|----------|
| **WARNING** | `payment_webhook_events` is unpartitioned but append-heavy (every gateway callback). The scaling gap is documented but should be addressed before production volume. Consider partitioning it in a future migration (e.g., 022). | `011_payments.sql:178-186` |
| WARNING | `payments.idempotency_key` is `VARCHAR(200)` UNIQUE. For high-concurrency payment initiation, this UNIQUE constraint creates a serialization point. If two identical requests hit simultaneously, one will fail with a unique violation — the application must handle this gracefully. | `011_payments.sql:43` |
| INFO | `payment_attempts.gateway_transaction_id` is nullable (may not be known until gateway responds). This is correct. | — |

---

### 012 — Installments & Refunds

**Strengths:**
- `installment_plans.number_of_installments` CHECK constraint limits to `(3, 4, 6)` — matches Tabby/Tamara exactly.
- `refunds.gateway_refund_id` UNIQUE prevents double-recording — correct.
- Partial index on overdue installments for scheduled jobs — practical.

**Issues:**

| Severity | Issue | Location |
|----------|-------|----------|
| WARNING | `installments.gateway_transaction_id` is nullable but has no UNIQUE constraint. If the same installment is charged twice by the gateway (edge case), duplicate records could appear. | `012_installments_refunds.sql:68` |
| INFO | Refund sum validation ("total refunds <= payment.amount") is NOT enforced at DB level. Application must validate this. Documented correctly in comments. | — |

---

### 013 — Promotions (Coupons)

**Strengths:**
- `CITEXT` for coupon codes — prevents `SAVE10` vs `save10` bypass.
- Atomic `used_count` increment pattern (`UPDATE ... WHERE used_count < max_uses`) — correct for concurrency.
- Cross-column CHECK constraint for percentage range — thorough.

**Issues:**

| Severity | Issue | Location |
|----------|-------|----------|
| WARNING | `coupon_usages.order_id` has no FK to orders (documented: orders is partitioned). Application must enforce integrity. If an order is deleted, coupon usage records become orphaned. | `013_promotions.sql:81` |
| INFO | `coupons.discount_value` uses `CHECK (discount_value > 0)` but doesn't enforce a maximum for `fixed` type. A typo like `999999.99` SAR would be accepted. | — |

---

### 014 — Product Reviews

**Strengths:**
- Admin moderation by default (`is_approved = FALSE`).
- Verified purchase link via `order_item_id` — prevents fake reviews.
- GIN index on `search_vector` for review FTS.

**Issues:**

| Severity | Issue | Location |
|----------|-------|----------|
| INFO | `product_reviews.user_id` has `ON DELETE SET NULL`. If a user is deleted, their reviews remain but become anonymous. | `014_reviews.sql:21` |
| INFO | `helpful_votes` is incremented by application logic. No optimistic locking or rate limiting at DB level — acceptable for this use case. | — |

---

### 015 — Notifications

**Strengths:**
- Lightweight outbox pattern via partial index on `sent_at IS NULL`.
- Per-user inbox and unread count indexes — practical.

**Issues:**

| Severity | Issue | Location |
|----------|-------|----------|
| WARNING | `notifications` is unpartitioned but append-heavy. Documented as a scaling gap (same as `payment_webhook_events`). Should be addressed proactively. | `015_notifications.sql:55-62` |
| INFO | No `updated_at` column — notifications are write-once (created, sent, read). This is correct; no UPDATE trigger needed. | — |

---

### 016 — Audit Logs

**Strengths:**
- Highest-volume table correctly partitioned monthly with BRIN index.
- Append-only design — no UPDATE/DELETE triggers (enforced by convention, not DB).
- GIN on `new_values` JSONB for compliance queries — forward-thinking.
- Comprehensive retention strategy documented (hot/warm/cold).

**Issues:**

| Severity | Issue | Location |
|----------|-------|----------|
| INFO | No explicit append-only enforcement (no BEFORE UPDATE/DELETE trigger to block writes). Consider adding `fn_block_hard_delete` + a no-UPDATE trigger for defense-in-depth. | `016_audit_logs.sql:54` |
| INFO | `audit_logs.actor_id` is nullable (system-generated events). No FK to users — correct, as audit must survive user deletion. | — |

---

### 017 — Supplemental Indexes

**Strengths:**
- Every index has a documented query it serves — no "just in case" indexes.
- Partial indexes with IMMUTABLE predicates only (the `installments_overdue` note is excellent).
- Covering indexes with `INCLUDE` for index-only scans on hot paths.

**Issues:**

| Severity | Issue | Location |
|----------|-------|----------|
| INFO | Total index count is now high (~60+). Monitor `pg_stat_user_indexes` for unused indexes after deployment. | — |

---

### 018 — Functions & Triggers

**Strengths:**
- Order status state machine enforced at DB level with JSONB adjacency map — clean and maintainable.
- Payment status state machine mirrors the order pattern — consistency.
- Inventory helper functions (`fn_reserve_inventory`, `fn_deduct_inventory`, `fn_release_inventory`) centralize locking protocol.
- Batch reservation (`fn_reserve_inventory_batch`) with ascending lock order — deadlock prevention.
- `fn_audit_variant_price_change()` — automated audit trail for price modifications.

**Issues:**

| Severity | Issue | Location |
|----------|-------|----------|
| **WARNING** | `fn_validate_order_status_transition()` uses JSONB adjacency map with `jsonb_array_elements_text()`. This is evaluated on every status UPDATE. For extremely high order volumes, the JSONB parsing overhead is non-trivial. Consider a hardcoded CASE/WHEN pattern for better performance, or document that this is acceptable at expected scale. | `018_functions_triggers.sql:174-226` |
| **WARNING** | `fn_set_updated_at()` is defined TWICE: once in `005_products_attributes_variants.sql` and again in `018_functions_triggers.sql`. Both use `CREATE OR REPLACE` so the second overwrites the first — harmless but creates confusion about ownership. The comment in 005 documents this overlap, which is good. | `005:622-630`, `018:23-31` |
| WARNING | `fn_validate_payment_status_transition()` has `failed: []` (terminal). The SIGN-OFF note says this needs confirmation. **This is an open design decision that must be resolved before production.** | `018_functions_triggers.sql:569-580` |
| INFO | `fn_audit_variant_price_change()` is an AFTER trigger. If the audit_logs INSERT fails (disk full, constraint), the price UPDATE still commits. This is correct (audit failure shouldn't block business operations) but means audit gaps are possible under disk pressure. | `018_functions_triggers.sql:481-525` |

---

### 019 — Materialized Views

**Strengths:**
- Five well-scoped materialized views covering daily sales, monthly revenue, product performance, inventory status, and category performance.
- All use `WITH NO DATA` + initial `REFRESH MATERIALIZED VIEW` — correct pattern.
- UNIQUE indexes enable `REFRESH CONCURRENTLY` — non-blocking reads during refresh.
- Refresh schedules documented with recommended pg_cron expressions.

**Issues:**

| Severity | Issue | Location |
|----------|-------|----------|
| **WARNING** | `mv_daily_sales` query filters `WHERE o.status NOT IN ('failed')` but doesn't filter by partition key (`placed_at`). At scale, the MV refresh query will scan ALL partitions. Consider adding a `placed_at` bound. | `019_materialized_views.sql:31-49` |
| WARNING | `mv_category_performance` uses a recursive CTE (`category_tree`) that walks UP from child to root. For a revenue rollup, child-category revenue will NOT roll up into parent categories correctly. | `019_materialized_views.sql:262-275` |
| WARNING | No `REFRESH CONCURRENTLY` scheduling is automated. The pg_cron setup is documented but not created. Without `pg_cron` installed and configured, all 5 MVs will become stale immediately after initial refresh. | — |

---

### 020 — RLS Policies

**Strengths:**
- RLS is ENABLED on all customer-scoped tables but with bypass policies — correct phased rollout approach.
- Coverage gap analysis is thorough (carts, password_reset_tokens, shipments, etc.).
- Phase 3 restrictive policies are documented as comments — ready for activation.

**Issues:**

| Severity | Issue | Location |
|----------|-------|----------|
| WARNING | `ENABLE ROW LEVEL SECURITY` on partitioned tables (`orders`, `order_events`) — verify that RLS propagates to partitions correctly in PG 14+. PG 14+ should be fine. | `020_rls_policies.sql:34,62` |
| INFO | The Phase 3 note about `order_placed_at` in RLS subqueries for partition pruning is critical and well-documented. | `020_rls_policies.sql:141-149` |

---

### 021 — Seed Data

**Strengths:**
- All seed data uses `ON CONFLICT DO NOTHING` — idempotent and safe to re-run.
- Comprehensive permission set with dot-notation codes.
- Confirmation block with row counts — useful for deployment verification.

**Issues:**

| Severity | Issue | Location |
|----------|-------|----------|
| **CRITICAL** | Lines 152-165 contain attribute_options seed data that is outside the transaction block. The `INSERT INTO attribute_options` references `attribute_definitions` rows (`color`, `size`) that no migration creates. **This INSERT will silently insert 0 rows.** | `021_seed_data.sql:152-165` |
| WARNING | The `attribute_options` seed requires `attribute_definitions` to exist first — a missing prerequisite. | `021_seed_data.sql:152-165` |
| INFO | `Free Shipping` is seeded as `is_active = FALSE` — correct, pending promotion configuration. | — |

---

## 4. Cross-Cutting Concerns

### 4.1 Transaction Safety

Every migration wraps its DDL in `BEGIN ... COMMIT`. This is generally safe for PostgreSQL DDL (which is transactional), with one exception noted in 001 (`pg_stat_statements`).

**Risk:** If any statement inside a migration fails, the entire migration rolls back. For large migrations like 005 (1400+ lines), a failure at line 1300 means all prior work is lost.

**Recommendation:** Consider splitting 005 into smaller, independently-committed transactions for easier debugging and partial rollback.

### 4.2 Naming Conventions

| Convention | Example | Verdict |
|-----------|---------|---------|
| Tables | `snake_case`, plural | Consistent |
| Columns | `snake_case` | Consistent |
| Indexes | `idx_<table>_<columns>` | Consistent |
| Triggers | `trg_<table>_<purpose>` | Consistent |
| Functions | `fn_<purpose>` | Consistent |
| Materialized Views | `mv_<purpose>` | Consistent |
| Custom SQLSTATEs | `P0001`–`P0011` | Consistent |
| ENUM types | `*_enum` suffix | Consistent |

**Verdict:** Naming conventions are well-enforced across all 21 migrations.

### 4.3 Security

| Area | Assessment |
|------|-----------|
| Password storage | `password_hash TEXT NOT NULL` — application-level bcrypt/argon2id. DB never sees plaintext. |
| Token storage | `token_hash` (SHA-256) for sessions and password reset — raw tokens client-side only. |
| API keys | Never stored in DB — documented explicitly in `payment_gateways.config`. |
| RLS | Prepared and phased — correct approach. |
| PCI-DSS | No card data columns anywhere — compliant by design. |
| Soft delete | Consistent pattern — audit trail preserved. |
| Audit logging | Automated for price changes; manual for other entities. |

### 4.4 Performance Considerations

| Concern | Assessment |
|---------|-----------|
| Index strategy | Excellent — partial, covering, BRIN, GIN all used appropriately. |
| Partitioning | 4 tables partitioned monthly (orders, order_events, inventory_movements, audit_logs) — correct candidates. |
| Locking | Advisory locks for catalog operations; `FOR UPDATE` for inventory — proper protocol. |
| Materialized Views | 5 MVs for reporting — avoids expensive ad-hoc aggregation queries. |
| JSONB usage | Well-constrained with CHECK validators — avoids unbounded JSONB growth. |

---

## 5. Summary of Issues by Severity

### CRITICAL (must fix before production)

| # | File | Issue |
|---|------|-------|
| 1 | `001_extensions_enums.sql` | `pg_stat_statements` failure rolls back enums. Split into non-transactional step or document pre-installation requirement. |
| 2 | `021_seed_data.sql:152-165` | `attribute_options` seed is outside transaction scope and will fail because `attribute_definitions` rows don't exist in any migration. |

### WARNING (should fix before production)

| # | File | Issue |
|---|------|-------|
| 3 | `018_functions_triggers.sql` | Payment `failed` status is marked terminal (`[]`) but needs explicit sign-off. Open design decision. |
| 4 | `019_materialized_views.sql` | `mv_category_performance` recursive CTE walks ancestors, not descendants — incorrect for revenue rollup. |
| 5 | `004_categories.sql` | No cascading trigger for `is_active` on category hierarchy. |
| 6 | `008_orders.sql` | `order_events` FK has no explicit `ON DELETE` behavior. |
| 7 | `011_payments.sql` | `payment_webhook_events` unpartitioned — scaling gap needs proactive plan. |
| 8 | `015_notifications.sql` | `notifications` unpartitioned — scaling gap needs proactive plan. |
| 9 | `018_functions_triggers.sql` | JSONB-based state machine in `fn_validate_order_status_transition` may need optimization at scale. |
| 10 | `005_products_attributes_variants.sql` | `fn_validate_variant_attributes()` is 190 lines — potential bottleneck under high concurrency. |

### INFO (nice to have)

| # | File | Issue |
|---|------|-------|
| 11 | `003_customers_addresses.sql` | Soft-delete comment is misleading — no `deleted_at` column on `addresses`. |
| 12 | `016_audit_logs.sql` | No append-only enforcement triggers (relies on application discipline). |
| 13 | Multiple | `pg_partman` recommended for partition management but not installed. |
| 14 | `019_materialized_views.sql` | No `pg_cron` extension created — MV refresh scheduling must be set up externally. |

---

## 6. Recommendations for Future Migrations

1. **022 — Partition `payment_webhook_events`** monthly by `created_at` (reference pattern from 016).
2. **023 — Partition `notifications`** monthly by `created_at`.
3. **024 — Add append-only triggers** to `audit_logs` (block UPDATE and DELETE).
4. **025 — Resolve payment `failed` status** — either allow retry (`failed → processing`) or enforce new-intent-only.
5. **026 — Add `attribute_definitions` seed data** for `color` and `size` before the attribute_options seed in 021.
6. **027 — Consider `pg_partman`** setup for automated partition creation beyond 2027.

---

*End of review.*
