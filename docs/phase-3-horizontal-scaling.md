# Phase 3: Horizontal scaling and load balancing

Status: local horizontal scaling, load distribution, bounded read recovery, replica restoration and functional regression verified. Phase 3 complete for the defined local product-service scope.

## Stage 1 results (local Compose)

| Check | Observed result |
|---|---|
| Nginx syntax | PASS |
| Healthy product replicas | 3/3 |
| Published backend API ports | None |
| Schema initialization | One successful exited job |
| Sequential catalog requests | 30/30 HTTP 200; 0 upstream retries |
| Requests per replica | 10 / 10 / 10 |
| Gateway smoke tests | 17/17 passed |

The catalog contained 82 products (80 seed products and two retained out-of-stock test fixtures). This establishes round-robin request distribution under a small sequential workload, not a measured throughput improvement.

## Scope

Scale the catalog/product service to three identical replicas on the same Docker host. It uses shared PostgreSQL, MongoDB and Redis, rather than per-container application state. Authentication, orders, and notifications remain single-instance to avoid changing rate-limit, checkout and event-processing behavior prematurely. This is replication of the application process, not database replication or multi-host high availability.

Compose removes the product container's fixed name and publishes no direct host ports for any backend HTTP API. The frontend continues to use port 8080 through Nginx. The single `product-schema` job runs Prisma `db push` without destructive flags, and product replicas start the existing application image only after that job succeeds. Its successful exited state is expected. Product replica health checks confirm the HTTP listener is accepting TCP connections; they are not a full dependency-readiness check.

Nginx uses a shared upstream zone, round-robin selection, and Docker DNS resolution refreshed every five seconds. The `resolve` parameter requires open-source Nginx 1.27.3 or later. The local catalog response header `X-Upstream-Addr` identifies the actual upstream destination and exposes internal addresses for development diagnostics; remove or restrict it before public deployment. Nginx can retry connection errors/timeouts; it does not opt into retrying already-sent non-idempotent requests. There is no active upstream health polling or zero-downtime guarantee during startup. Order-to-product HTTP communication remains direct through Docker DNS, not the Nginx pool.

## Stage 1: Verify distribution

From the repository root in PowerShell, with the Phase 2 images already present:

```powershell
docker compose up -d --no-build --pull never auth-service product-service order-service
docker compose up -d --no-deps --force-recreate --pull never api-gateway
docker compose exec -T api-gateway nginx -t
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase3-distribution.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\baseline-smoke.ps1 -ExpectSeed -ViaGateway
```

Expected: three healthy product replicas, 30 successful catalog requests split across all three, no published backend HTTP ports, and 17 smoke checks passing. The one-time schema job exits with status zero. The suite defaults to gateway mode; `-ViaGateway:$false` only applies to older configurations with direct ports.

## Stage 2: Failure and regression verification

First controlled stop results: immediate post-stop requests 19/20 successful (one HTTP 502), stable two-replica distribution 20/20 (10 per replica), restored three-replica distribution 30/30 (10 per replica). The stopped container was successfully restored. These results do not establish seamless failover; the strict test correctly failed and the conditional functional regression did not run. Inspect the Nginx error log before attributing the transient failure to a particular cause.

The subsequent gateway error log confirms that a connection to the stopped replica (`172.18.0.14:3002`) timed out, the upstream was temporarily disabled, and the request encountered `no live upstreams` before returning 502. A following catalog request returned 200. The timeout matching the DNS refresh interval is a plausible timing interaction, not conclusively proven from these logs. The catalog's connect timeout is now reduced from 5 seconds to 1 second (other routes unchanged), while keeping existing transport retries and DNS discovery. Gateway logs now record upstream addresses, upstream statuses and connection/request timings. Repeated failover verification is required to assess this mitigation; the timeout change is not a guarantee of seamless failover.

The shorter timeout alone did not eliminate the transition failure: another trial returned 19/20 immediate successes, with a failed upstream trace of `172.18.0.14:3002, product_pool`. Both surviving replicas handled all 20 steady-state requests, and all three handled all 30 requests after restoration. A bounded, internal recovery route now handles gateway-generated HTTP 502 for catalog GET/HEAD requests only, using a separate short-lived Docker DNS lookup, at most two upstream attempts, and no recursive recovery. Writes are not replayed through this route; the original primary upstream configuration remains in use for normal traffic. `X-Catalog-Recovery` identifies use of the recovery path, and the test parses the final upstream address even after an internal redirect. Actual recovery effectiveness must be verified by repeating the fault test.

### Final verified results (after bounded read recovery)

| Trial | Immediately after stop | Stable degraded state | After restore | Recovery-path responses |
|---|---|---|---|---|
| 1 | 20/20 | 20/20 | 30/30 | 1 |
| 2 | 20/20 | 20/20 | 30/30 | 0 |
| 3 | 20/20 | 20/20 | 30/30 | 0 |
| Total | 60/60 | 60/60 | 90/90 | 1 |

All 210 catalog requests across three consecutive fault trials succeeded. Each immediate post-stop trial reported one upstream retry; one trial explicitly exercised the new recovery path. Stable degraded-state requests split 10/10 across the two survivors; restored-state requests split 10/10/10 across the three replicas. Nginx syntax validation succeeded. The full functional regression passed all 41 checks, including JWT auth, product mutations, shared-cache invalidation, order safety, demo checkout, RabbitMQ/MailHog delivery, admin role cleanup and invoice/tracking. It retained another out-of-stock test fixture and unpaid demo order. No existing database records were deleted or real payments performed.

The controlled failover script checks three healthy replicas, stops one, immediately sends 20 catalog requests (without waiting for DNS refresh), verifies another 20 requests across both surviving replicas, and restarts the exact stopped container in a `finally` block. It then checks all three healthy replicas receive traffic again. If automatic recovery fails, the script prints the exact manual `docker start` command. No shared database, volume, or image is modified. This samples availability immediately after stopping the replica and in the stable degraded state; it does not measure continuously during the stop command or prove zero downtime for all operations. The three trials stopped the same product replica. Nginx, the Docker host and shared data stores are still single points of failure; order-to-product communication bypasses this recovery route. There is no measured throughput or latency improvement yet.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase3-failover.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\baseline-functional.ps1 -CreateTestUser -VerifyOrderSafety -VerifyDemoCheckout -VerifyAdmin -ViaGateway
```

Run the full functional regression only after successful restoration. It creates the same synthetic fixtures as the Phase 2 regression, without real payment or deletion of existing data. The next phase is client-aware API rate limiting; the gateway address and catalog diagnostic headers remain local-development configuration.
