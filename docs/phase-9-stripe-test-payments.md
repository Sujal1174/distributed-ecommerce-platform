# Phase 9 - Stripe test-mode checkout

## Step 9A: backend foundation (verified in demo mode)

The Phase 8 Kubernetes deployment remains in unpaid demo mode. The order
service now prepares a Stripe-hosted Checkout Session when explicitly enabled
with test credentials. Only `sk_test_` credentials are accepted and a signing
secret is required. The API returns the hosted URL, never a raw payment form.
The existing server-side price validation and transactional product inventory
reservation apply to both checkout modes.

The schema adds `paymentMethod` (default `demo` for existing local orders) and
nullable `checkoutSessionId`; the schema Job uses `prisma db push` without
reset or data-loss flags. The Docker Compose default is unchanged.

Checkout uses card payments only, USD, and a one-hour session expiry. A stable
Stripe idempotency key per order permits recovery of the same session from the
authenticated owner-only payment endpoint. A successful signed webhook retrieves
the current Stripe Session, checks its identity, test mode, amount and currency,
and conditionally confirms the order once. An expired unpaid session cancels
the pending order and retries idempotent inventory release on subsequent webhook
delivery. Direct admin cancellation of Stripe orders is blocked (refunds and
explicit payment-aware cancellation are not yet implemented).

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase9-backend.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase8-smoke.ps1 -CreateTestOrder
```

The script builds only order-service, runs matching/session validation unit
tests, applies the additive schema and rolls out only order-service. It does not
activate Stripe or change any Kubernetes secrets. Frontend, sandbox credentials,
CLI webhook forwarding and real sandbox end-to-end tests are subsequent steps.

Observed: order-service compiled, all 11 validation unit tests passed, Prisma
reported the existing database was in sync after the additive schema change,
and the Deployment rolled out. Kubernetes smoke passed with 80 products,
eight categories, 30/30 catalog requests (8/9/13 across the three Pods),
synthetic JWT authentication, an unpaid demo order and exactly one stock
allocation with version increment, owner lookup and MailHog notification.

## Step 9B: storefront and explicit unpaid cancellation (verified in demo mode)

The frontend reads the configured payment mode and redirects a Stripe order to
hosted Checkout only when enabled. It clears the cart once an order is known
to exist; if initialization fails with a known order ID, it opens that order
instead of creating another. The order detail page displays payment status from
the server (not redirect query parameters), polls pending payment briefly, and
offers owner-only resume and cancellation actions.

The owner cancellation endpoint retrieves and expires an open Checkout Session
before cancelling the unpaid order. Both this endpoint and the signed expiry
webhook use the same guarded state transition and idempotent inventory release.
Paid, completed, mismatched or unverified sessions cannot be cancelled through
this path. If the session identity was not persisted, resume the same order
first. The existing demo mode is unchanged. The browser may still need a manual
refresh if webhook delivery exceeds its bounded polling window.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase9-storefront.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase8-smoke.ps1 -CreateTestOrder
```

No schema change or Stripe activation is needed for this step. Seven additional
pure cancellation guard tests are included; provider cancellation, webhook
delivery, stock release and browser flow need the sandbox end-to-end test.

Observed: both images built, all 18 unit tests passed, the order and frontend
Deployments rolled out, and demo regression passed. The 30 catalog requests
were distributed 12/5/13 across the three product Pods. The synthetic order
allocated one unit with a version increment and reached MailHog.

## Step 9C: local sandbox configuration (verified)

Select the same sandbox in Stripe Dashboard and Stripe CLI. Enter its `sk_test_`
secret at the script's masked prompt; the script authenticates it, compares the
account ID with the CLI login, and obtains the local listener signing secret
without displaying the value. Credentials are sent to the Kubernetes API on stdin,
stored in a dedicated Secret `ecommerce-stripe-test`, and referenced by only
order-service. Kubernetes Secrets are base64 encoded, not automatically encrypted
at rest; this is a local-cluster configuration, not a production secrets vault.
No keys enter Git. The base deployment and Compose retain demo mode; an explicit
strategic patch activates test checkout and sets the hosted return URL to the
Ingress endpoint at `http://localhost:8080`. No image rebuild is required.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase9-configure-stripe.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase8-smoke.ps1 -ExpectStripe
```

After smoke passes, keep these commands running in **separate terminals**:

```powershell
kubectl --context docker-desktop -n ecommerce-k8s port-forward svc/ingress-controller 8080:80 --address 127.0.0.1
```

```powershell
stripe listen --events "checkout.session.completed,checkout.session.expired" --forward-to http://127.0.0.1:8080/api/order/webhook/stripe
```

The listener prints its signing secret; do not share it. Keep the listener on
while test orders are pending. Do not switch back to demo mode or rotate the
secret mid-payment. Base manifests can reset the opt-in patch on reapply. No
public webhook endpoint or Dashboard webhook registration is necessary for
this local flow. Stripe test payment validation is pending until Step 9D.

Observed: sandbox API key and CLI account matched, dedicated Secret applied,
order Deployment rolled out without rebuilding images, and core smoke passed
in Stripe mode. Unsigned webhook requests were rejected, payment actions
required authentication, 80 products/eight categories remained available,
and 30/30 requests reached the three product Pods (9/11/10).

## Step 9D: end-to-end sandbox tests (verified)

With Ingress forwarding and the Stripe CLI listener active, sign up using a
synthetic `@example.com` account, add a stocked product, submit checkout and
complete the provider-hosted payment with Stripe's test card. Verify the
returned order detail reports test payment confirmation. Supply its full local
order UUID (not the hosted Checkout URL) to the read-only verification script:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase9-verify-paid.ps1
```

This checks the local order against the real sandbox Checkout Session and
PaymentIntent, amount, persisted payment timestamp, retained inventory
reservation and matching MailHog confirmation email. It does not create or
modify orders, call live Stripe APIs, or expose credentials. Follow with separate
declined-payment, cancellation/release and duplicate-event tests before closing
Phase 9.

Observed on 27 December 2026 (local time): a storefront order for three
products totaling USD 85.99 (including shipping) completed using a Stripe test
card. Local confirmation and paidAt were persisted, the Stripe Checkout
Session and succeeded PaymentIntent matched the order and amount, inventory
reservation quantities matched all items, and one matching payment confirmation
email was found in MailHog.

The controlled negative-path script creates a separate synthetic order and two
synthetic users, verifies exact stock/version deltas and owner-only payment
actions, opens the same hosted session via resume, and waits for the user to
attempt Stripe's generic decline test card (4000 0000 0000 0002). It checks
provider failure evidence, then expires/cancels the unpaid session and verifies
stock restoration, one version increment, repeat cancellation safety, and
provider expiry. It attempts safe unpaid-order cancellation on a failed run
when the order ID is known. It never touches the earlier paid order.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase9-decline-cancel.ps1
```

Run with Ingress and the CLI listener still running, and avoid concurrent
catalog modifications during the inventory checks. Use only the decline test
card; no successful payment is intended in this trial. The test retains its
synthetic users and cancelled order for evidence.

Observed: the generic decline produced a genuine `payment_intent.payment_failed`
event with zero amount received; the pending reservation stayed unchanged;
another user was denied resume and cancellation; owner resume reused the
same hosted URL; cancellation restored the original stock and incremented
the version once; repeat cancellation did not increase stock or version;
the expired session was unpaid and could not resume, and the reservation was
persisted as released.

The final replay experiment uses the existing synthetic paid and cancelled
order IDs. It retrieves their genuine sandbox events, signs the unmodified
event contents with the configured local test signing secret, and replays
each event twice through Nginx. This is a controlled local replay, not a
Stripe-managed delivery retry. It verifies four HTTP acknowledgments, exact
order and inventory snapshots before/after, and no additional payment
confirmation emails observed during a 60-second window. No new orders,
charges or provider state changes are requested. Avoid changing the catalog
during the test.

```powershell
$paid = Read-Host 'Existing synthetic paid order UUID'
$cancelled = Read-Host 'Existing synthetic cancelled order UUID'
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase9-replay-webhooks.ps1 -PaidOrderId $paid -CancelledOrderId $cancelled
```

Observed: two completed and two expired event replays returned successful
acknowledgments. Paid/cancelled order fields (including the original paidAt),
both reservations and all involved product stock/version values remained
unchanged; no additional payment confirmation email was observed during the
60-second observation period. All Phase 9 test scenarios passed locally.

Limitations: Stripe session initialization can have an ambiguous outcome; stock
is intentionally retained rather than released while a payment could exist.
Recover via the same order/payment endpoint if possible. If no session exists
and the retry window expires, manual reconciliation is needed. Separate order
creation HTTP requests are not yet idempotent. RabbitMQ publication remains
best-effort after state changes (no transactional outbox), and automatic crash
reconciliation and refunds are outside this step. Stripe integration is verified
in sandbox only; production-grade payment processing, durable webhook recovery
after listener downtime, and exactly-once notification delivery are not claimed.
