# Phase 4: API rate limiting

Status: Phase 4 complete for the defined local gateway scope; rate-limit enforcement, cooldown recovery, gateway smoke, replica distribution, and full functional regression verified.

## Observed local test results

| Check | Result |
|---|---|
| Auth service image rebuild | PASS |
| Nginx configuration syntax | PASS |
| 30 malformed login POSTs with varying spoofed forwarding headers | 13 HTTP 400 from validation; 17 HTTP 429 |
| Alternative auth POST paths | All 5 rejected with HTTP 429 while the shared auth POST budget was exhausted |
| Browser CORS and Retry-After on 429 | PASS; untrusted origin not allowed |
| Unrelated traffic during auth throttling | Browser preflight 204, catalog 200, unauthenticated order request 401 |
| 240 concurrent read requests across catalog and order APIs | 94 HTTP 200, 146 HTTP 429; no other status codes |
| Cooldown (28 seconds) | Invalid login returned 400 again; catalog returned 200 |
| Post-change gateway smoke suite | 17/17 passed; 3 healthy product replicas and successful schema initialization |
| Post-change product distribution | 30/30 successful; 10/10/10 across replicas; 0 retries and recovery-path responses |
| Post-change functional regression | 41/41 passed, including authentication/refresh, order safety, demo orders, ownership, admin changes, cache invalidation, and RabbitMQ/MailHog notification |

These are observed results for a bounded local enforcement test, not a throughput benchmark or demonstration of separate physical client IPs. The 429 responses were intentional, and the test created no accounts or orders.

## Design

The Phase 3 gateway is the only published backend HTTP API. Nginx's shared-memory leaky-bucket limiter enforces two independent per-peer-IP budgets before a request reaches a service replica:

| Scope | Sustained rate | Burst | Excess |
|---|---|---|---|
| All requests to auth, catalog and order API locations (including OPTIONS) | 60 requests/second | 80 | HTTP 429 |
| Auth POST routes (login, registration, refresh token, password reset) | 30 requests/minute | 12 | HTTP 429 |

Both limits apply to auth POST; auth GET/PUT and preflight only use the general budget. `nodelay` permits available burst capacity immediately rather than queuing excess requests. Internal catalog retry does not consume another external request budget. Gateway-generated 429 responses return JSON and a conservative `Retry-After: 2` (seconds), plus CORS for the local storefront origin. This is an initial development configuration, not a measured safe production rate. Heap/cache/backend costs differ per request; tune with Phase 5 measurements.

The limiter uses `$binary_remote_addr` (the TCP peer seen by Nginx), not user-supplied forwarding headers. Docker Desktop's NAT can collapse host clients onto one IP; different IP isolation is not demonstrated by changing headers. The old Express limiter (100 requests per 15 minutes for every auth route) counted the gateway as the same peer; Compose now explicitly sets `GATEWAY_RATE_LIMITING=true` to disable that duplicate limiter on the private auth service only. It remains enabled for standalone development. Ensure no direct public auth port is exposed when this flag is enabled.

The shared zone covers all Nginx workers on this single gateway, not multiple gateway machines; a gateway restart resets its counters. Account-based abuse protection, distributed shared rate-limit state (e.g. Redis), active DDoS mitigation and trusted proxy IP configuration for a future deployment are outside this local scope. Internal service-to-service requests bypass edge limits. `limit_req` is logged alongside upstream status and timing. Rate limiting is not authentication or authorization.

The recovery path for catalog reads remains bounded and does not recursively rate-limit internal proxy attempts. Rate-limit rejections do not trigger the catalog 502 recovery path. Phase 5 load testing must distinguish intentionally throttled HTTP 429 responses from upstream failure and, when measuring maximum backend throughput, use a documented benchmark configuration rather than misinterpreting gateway caps.

## Local verification (PowerShell from repository root)

```powershell
docker compose up -d --no-deps --build auth-service
docker compose up -d --no-deps --force-recreate --pull never api-gateway
docker compose exec -T api-gateway nginx -t
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase4-rate-limits.ps1
```

The bounded test submits malformed login bodies (no accounts are created), varies spoofed forwarding headers, validates 429 JSON, Retry-After and CORS, checks other authentication POST routes share the budget, confirms browser preflight and unrelated catalog/order access, then sends a burst of concurrent read-only requests and verifies recovery after cooldown. This may briefly throttle local storefront traffic. The test does not attempt to change the host's IP or network configuration.

After this test succeeds, run the existing gateway smoke, product distribution, and full functional regression suites to check normal application behavior:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\baseline-smoke.ps1 -ExpectSeed -ViaGateway
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase3-distribution.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\baseline-functional.ps1 -CreateTestUser -VerifyOrderSafety -VerifyDemoCheckout -VerifyAdmin -ViaGateway
```

The functional test created synthetic accounts, another unpaid demo order, and an out-of-stock product fixture; the temporary administrator was demoted. No existing data was deleted or real payment performed. The next phase is controlled load testing and performance benchmarking with k6.
