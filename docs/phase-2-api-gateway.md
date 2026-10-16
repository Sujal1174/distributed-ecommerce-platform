# Phase 2: Nginx API gateway

Status: Phase 2 complete for local development; Nginx, API regression, rebuilt storefront and browser gateway traffic verified.

## Verification results (2026-12-25, local Compose)

| Check | Result |
|---|---|
| `nginx -t` | PASS |
| Gateway smoke suite | 15/15 passed; all 11 services running, gateway healthy |
| Frontend Docker build | PASS |
| Functional regression via gateway | 41/41 passed |
| Browser storefront after rebuilding | Catalog, authenticated profile and existing order history, cart total, and unpaid demo checkout screen verified |
| Browser gateway access logs | PASS; Chrome requests from `http://localhost:3000` to all three API prefixes confirmed |

The Nginx access log confirms successful browser requests to `/api/auth/me`, `/api/catalog/categories`, `/api/catalog/products`, `/api/order/orders`, and `/api/order/checkout/config`. Catalog pagination and category filtering returned HTTP 200; conditional catalog requests also returned HTTP 304. A browser profile request initially returned HTTP 401 and was followed by HTTP 200; token refresh was independently verified by the functional suite.

The functional suite verified query parameters, JWT login/refresh and authorization, order safety, unpaid demo order creation, RabbitMQ-to-MailHog notification delivery, invoice/tracking and admin operations. It left the synthetic fixture out of stock and demoted the temporary administrator. The browser test added one cart item, opened checkout without submitting an order, and restored the initially empty cart. The catalog contained 81 products before the regression run (80 seed products plus one earlier test fixture), and the run retained another out-of-stock fixture. No real payment or database deletion was performed.

## Design

The storefront remains at `http://localhost:3000`. Browser API requests now use one base URL, `http://localhost:8080`, and Nginx routes requests by prefix.

| Gateway path | Internal Docker destination | Example upstream path |
|---|---|---|
| `/api/auth/` | `auth-service:3001` | `/login` |
| `/api/catalog/` | `product-service:3002` | `/products` |
| `/api/order/` | `order-service:3003` | `/orders` |

The gateway strips its routing prefix, leaves query strings and request bodies available to the backend, and forwards Authorization. Backend authentication, authorization and CORS remain responsible for their existing checks. Docker DNS resolves services by name. Internal order-to-product communication and RabbitMQ messaging do not go through Nginx. `/health` reports gateway liveness only, not backend readiness.

The existing backend host ports are retained for direct debugging and comparison in this phase. The gateway is published only on loopback for local development. This is not yet a production security boundary or a load-balanced deployment. The existing auth service limiter sees the gateway as one peer; client-aware throttling is deferred to Phase 4. The gateway sets a 30 MB request body limit; Cloudinary uploads remain unverified. Real Stripe payments remain deferred. Remote frontend deployment now requires a reachable gateway URL in `NEXT_PUBLIC_API_GATEWAY_URL`; cloud deployment is not verified.

## Verify (PowerShell from repository root)

First start only Nginx and test its routing against existing services:

```powershell
docker compose up -d --no-deps api-gateway
docker compose exec -T api-gateway nginx -t
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\baseline-smoke.ps1 -ExpectSeed -ViaGateway
```

After those pass, rebuild only the frontend to embed its new public API URL, then run functional regression:

```powershell
docker compose up -d --no-deps --build frontend
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\baseline-functional.ps1 -CreateTestUser -VerifyOrderSafety -VerifyDemoCheckout -VerifyAdmin -ViaGateway
```

The final command creates synthetic accounts, an unpaid demo order, local emails and an out-of-stock test product; see Phase 1 for fixture details. No existing data is deleted. The `-ViaGateway` switch selects gateway paths; omitting it retains the original direct-port tests. Verify browser catalog, authenticated profile, orders, cart and checkout UI on port 3000, then inspect gateway access logs for browser traffic:

```powershell
docker compose logs --tail=300 api-gateway | Select-String 'GET /api/' | Select-String 'Chrome/'
```
