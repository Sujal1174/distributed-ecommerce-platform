# Phase 7 — Optimistic concurrency control

## Source audit

Product inventory is owned by the product service in PostgreSQL. All three
replicas share that database. Before Phase 7, the admin product update performed
an unconditional write after reading a product, so a delayed editor could
overwrite a newer stock or price. Order creation reads fresh catalog stock and
price and checks requested quantity, but does not decrement inventory. Two
simultaneous orders can both pass that check. Order-status writes also read and
then update unconditionally, and RabbitMQ publishing is not transactional with
the order database. These are distinct consistency problems.

## Step 7A — Version-protected product updates

Implemented and locally verified on 26 December 2026. The additive Prisma schema field
`version Int @default(0)` preserves existing products and stock. Each
successful admin edit atomically matches the product ID and supplied
`expectedVersion` and increments the database version. A stale request gets
HTTP 409 with code VERSION_CONFLICT; a missing or malformed version gets 400.
This compare-and-swap is enforced by PostgreSQL, not by in-memory locks.

The admin frontend submits the version of the product it originally opened
and asks the administrator to reload on conflict. Existing catalog cache entries
without a version are refreshed lazily. Existing Redis invalidation remains
after a successful edit, and checkout lookup reads the authoritative database.
Seed reruns no longer reset existing stock and increment existing versions
when refreshing seed data. Do not rerun seeding for this schema update.

The regression script uses a synthetic product and a temporary synthetic admin.
It sends six concurrent updates with the same version but different stock
values, expects exactly one 200 and five 409s across at least two upstreams,
checks the winning stock and a single version increment using the uncached
checkout endpoint, then verifies that a stale retry does not change the row.
It retains the product out of stock and demotes the synthetic admin as before.
The schema job exited successfully; all 30 distribution requests succeeded (10
per replica), all 43 functional checks passed, and the concurrent edit produced
one 200, five 409 responses, version 2 to 3, and three distinct upstreams.

The API contract now requires expectedVersion for **all** product PUT requests;
existing clients must read a product first. This is an intentional change and
the frontend and regression script have been updated together.

## Step 7B — Checkout stock allocation

Implemented and locally verified on 26 December 2026, including final smoke
and observability regression checks. For demo checkout, the order service
generates an order ID, then calls the product service's private inventory
listener (port 9465, not published or routed through Nginx). Both services use
the same local INVENTORY_INTERNAL_TOKEN; replace it for non-local deployment.
All replicas use the same PostgreSQL database.

- Within one transaction, insert a reservation keyed by order ID and allocate
  all requested items in deterministic product-ID order. Each decrement is
  guarded by the current version and stock >= quantity. A concurrent edit or
  decrement invalidates that version. Retry contention up to five attempts;
  insufficient stock or changed price returns 409. A multi-item failure rolls
  back all decrements, versions and reservation rows.
- A replay of the identical reservation is successful without decrementing
  twice; a different payload or a released operation is rejected. Release
  atomically marks the reservation released and restores stock and versions
  once. Releasing an unknown operation creates a tombstone to block late
  allocation. Product rows referenced by reservation history cannot be hard
  deleted; this preserves audit/compensation records.
- Create the order only after allocation succeeds. On failure, attempt
  compensation (after checking whether an ambiguous order write committed).
  The order's additive inventoryReserved flag distinguishes new demo orders
  from historical orders and Stripe orders. Cancelled allocated orders restore
  stock; repeated cancellation may retry a failed release without duplication.
  Order status updates compare the previous status to avoid lost transitions.
- Invalidate affected Redis catalog/detail keys after a committed allocation
  or release. Redis is not the source of truth; checkout reads PostgreSQL.

### Local verification

Perform additive schema updates without resetting databases:

```powershell
docker compose up --no-deps --build --force-recreate --exit-code-from product-schema product-schema
docker compose up -d --no-deps --no-build product-service
docker compose up -d --no-deps --build order-service
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase3-distribution.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\baseline-smoke.ps1 -ExpectSeed -ViaGateway
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\baseline-functional.ps1 -CreateTestUser -VerifyOrderSafety -VerifyDemoCheckout -VerifyAdmin -VerifyInventory -ViaGateway
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase6-observability.ps1 -VerifyNotifications
```

The baseline demo order now consumes one seeded product unit (as a delivered,
unpaid demo order). The extra inventory test uses two synthetic products:
six competing demo checkout requests for two units should produce exactly two
created orders and four conflicts, zero remaining stock, and exactly two
persisted orders for that fixture. Cancellation restores both units once;
the fixtures are then retained out of stock. An internal probe tests stale
prices, multi-item rollback, replay across all three replicas, released keys,
and unauthorized access. No existing records are deleted.

### Verified functional results

- Both affected backend images built successfully and the product schema job exited 0.
- All 30 distribution requests succeeded (10 per replica; no upstream retry or recovery).
- All 48 functional checks passed, including the Phase 7A version conflict test.
- Six simultaneous demo checkout requests for two units returned two HTTP 201
  and four HTTP 409 responses; exactly two orders persisted and stock reached zero.
- Repeated cancellations restored exactly two units. The internal probe confirmed
  multi-item rollback, version preservation on rollback, stale-price rejection,
  duplicate-safe reserve/release across three replicas and blocked late allocation.
- The inventory endpoint rejected unauthorized access and was not exposed via the
  public gateway. Synthetic fixtures remained out of stock; the test admin was demoted.
- Final 17/17 baseline smoke checks passed, all seven Prometheus targets were
  healthy, and all observability and notification checks passed.

### Consistency limits

This is a small compensating workflow, not a distributed ACID transaction.
A process crash or prolonged network/database outage between allocation and
order creation/compensation can leave a reservation requiring reconciliation;
the operation ID is logged when such failures are detected. Cancellation that
cannot release stock returns 503; repeating it retries the release. There is
no automatic reconciler, expiration, transactional outbox, or exactly-once
email delivery. Client-level duplicate checkout POSTs generate separate order
IDs (internal retries are idempotent, not arbitrary client retries). The
existing RabbitMQ publishing and Stripe webhook limitations are not resolved.
Real Stripe checkout retains its previous behavior; stock allocation is only
implemented for demo mode. Administrative stock edits are absolute available
stock adjustments, not inventory ledger movements. Cache reads can briefly
be stale during concurrent invalidation; database checks remain authoritative.
