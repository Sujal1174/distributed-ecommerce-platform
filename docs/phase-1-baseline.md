# Phase 1 — Local application baseline

## Verification record

Verified using Docker Desktop on Windows, December 2026. The original repository is attributed in the README and the MIT license is preserved.

| Evidence | Result |
|---|---|
| Original smoke suite | 8/8 passed; ten containers running, 80 products, eight categories |
| Latest functional regression suite | 41/41 passed; catalog, authentication, order safety, demo checkout, notification and admin workflows |
| Browser storefront | Cart add/remove, increase/decrease quantity, totals, refresh persistence and checkout screen verified |
| Docker image builds | All application services built successfully during Phase 1 |

The scripted demo checkout created an unpaid order; another user was denied access to its details, tracking and invoice. RabbitMQ delivered the order event to the notification service, and the correct recipient's email was captured in MailHog. The admin suite verified product creation, editing, invalid input rejection, duplicate slug rejection, order fulfillment, and cleanup of temporary administrator privileges. Synthetic database records were retained; no existing records were deleted. One additional out-of-stock fixture remains in the catalog after the admin run.

## Engineering changes

- Fixed Express 4 async error handling, profile field allowlisting and validation.
- Enforced product request validation and handled Prisma constraint errors.
- Introduced a non-cached product lookup for checkout and server-side price/stock checks before creating orders.
- Fixed order ownership verification and distinguished fulfillment from payment state.
- Added explicit local demo checkout mode, with no card processing, and surfaced checkout errors in the storefront.
- Connected order events to MailHog SMTP using the actual customer email; recorded failed delivery instead of falsely reporting success.
- Fixed product updates (including zero stock and boolean featured values), category cache invalidation and admin editing UI.
- Removed automatic acceptance of destructive Prisma schema changes; ensured LF shell scripts and tracked the frontend public directory.
- Added repeatable PowerShell smoke and functional tests; changed CI to build each service and fail on build/type errors rather than hiding them.

## Reproduce

From the repository root, in PowerShell:

```powershell
docker compose up -d --build
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\baseline-smoke.ps1 -ExpectSeed
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\baseline-functional.ps1 -CreateTestUser -VerifyOrderSafety -VerifyDemoCheckout -VerifyAdmin
```

Use the final command only on a local demo installation. It creates synthetic accounts, one demo order, local emails and an out-of-stock test product; it temporarily provisions and then demotes a synthetic admin. The temporary access token is not printed and expires ordinarily. The test fixtures are retained. Repeated runs add more fixtures. To run only catalog and authentication checks, omit the three `-Verify...` switches. The smoke suite expects at least 80 products and at least ten products in each seeded category, not exactly 80 after fixtures have been added.

## Boundaries and remaining work

- The local demo baseline is verified, but Stripe test-mode card confirmation and webhooks have not been tested end-to-end; the storefront does not offer card payment yet. Do not claim payment integration is complete.
- Password-reset email and Cloudinary image upload are not verified as complete. Review creation, admin UI interactions and product deletion (intentionally not tested against user data) remain separate verification tasks.
- Stock reads are validated but not reserved/decremented atomically; order concurrency and overselling prevention are planned for Phase 7.
- RabbitMQ does not yet provide durable outbox/publisher-confirm and idempotent consumer semantics. Failed email delivery is recorded, but full replay/dead-letter handling remains future work.
- The local Compose credentials are development-only; no production deployment or security certification is implied.
- GitHub Actions workflow changes are source-reviewed but have not been run on a remote runner.

## Next architectural phase

Phase 2 will add Nginx as a unified API entry point after the local baseline is accepted. Do not claim gateway routing, replication, rate limiting, performance benchmarks, monitoring or Kubernetes features until the respective phases are implemented and tested.
