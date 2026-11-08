# Distributed system architecture

This describes the locally tested final implementation. The [README](../README.md) provides the high-level request and data flow; [Phase 8](phase-8-kubernetes-deployment.md) and [Phase 9](phase-9-stripe-test-payments.md) describe deployment and payment configuration.

## Network boundaries and service ownership

| Component | Internal endpoint | Responsibility / state |
|---|---|---|
| Frontend | frontend:3000 | Next.js storefront; client-side cart and authentication context |
| Nginx | api-gateway:80 | API prefix routing, JWT header forwarding, rate limits, bounded catalog read recovery |
| Authentication | auth-service:3001 | Users, credentials, JWT issuance, auth PostgreSQL database |
| Product | product-service:3002 | Catalog, categories, price and stock; product PostgreSQL database, MongoDB reviews, Redis catalog cache |
| Private inventory | product-service:9465 | Shared-token-protected reservation/release API on the same product Pods; inventory records in product PostgreSQL database |
| Order | order-service:3003 | Orders, ownership, payment state and Stripe integration; order PostgreSQL database |
| Notification | RabbitMQ consumer | Order notifications, MongoDB records, local SMTP via MailHog |
| Metrics | backend port 9464 | Prometheus counters, latency histograms and process metrics; not gateway APIs |

Services communicate by DNS names rather than fixed container or Pod IPs. Cross-service IDs are references, not foreign keys across databases. Product replicas share the same cache and database; product stock is not independently replicated by application code.

## Checkout and inventory

```mermaid
sequenceDiagram
    participant B as Browser
    participant G as Ingress / Nginx
    participant O as Order service
    participant P as Product service
    participant DB as Product PostgreSQL
    participant S as Stripe sandbox
    participant C as Local Stripe CLI
    participant R as RabbitMQ
    participant N as Notification worker

    B->>G: POST /api/order/orders (JWT)
    G->>O: Authenticated order request
    O->>P: Fetch current prices and stock
    P-->>O: Current catalog data
    O->>P: Reserve items using order UUID (port 9465)
    P->>DB: Transaction with stock and version checks
    alt Insufficient stock or conflicting allocation
        P-->>O: HTTP 409
        O-->>B: Order rejected via gateway
    else Reserved
        P-->>O: Reservation persisted
        O->>O: Persist local order and allocation state
        O->>S: Create or reuse test Checkout Session
        S-->>O: Hosted Checkout URL
        O->>O: Persist Checkout Session ID
        O->>R: Publish order.created
        O-->>B: Order and Checkout URL via gateway
        B->>S: Complete sandbox payment
        S-->>C: checkout.session.completed
        C->>G: Signed webhook
        G->>O: Raw webhook body
        O->>S: Retrieve and validate current Session
        O->>O: Conditional paid-state transition
        O->>R: Publish payment confirmation on transition
        R-->>N: Deliver event asynchronously
        N->>N: Send local email via MailHog
        B->>G: Read current order state
        G->>O: Owner order lookup
        O-->>B: Confirmed test payment via gateway
    end
```

The diagram shows successful sandbox checkout and the inventory conflict branch, not a distributed transaction. The actual reservation workflow includes bounded retries and compensation on definite order failures. Inventory updates are transactional inside the product database, using stock and version conditions to prevent overselling in the tested workload. The order database commits independently.

An unpaid owner cancellation verifies the provider session, expires an open session and conditionally cancels the pending order, then releases the reservation idempotently. A duplicate signed event is safe under the tested conditions because payment transitions are conditional and inventory release is keyed by order ID. A browser return URL is not evidence of payment. Demo checkout omits the Stripe steps and remains unpaid. See [Phase 7](phase-7-optimistic-concurrency-control.md) and [Phase 9](phase-9-stripe-test-payments.md) for failure handling and unresolved crash windows.

## Monitoring and autoscaling

```mermaid
flowchart LR
    G["Nginx gateway"] -->|"stub_status 8081"| E["Nginx exporter"]
    A["Auth / order / notification metrics"]
    P["Product Pod metrics"]
    D["Headless product-metrics Service"]
    PR["Prometheus"]
    GR["Grafana dashboard"]
    PR -->|"Scrape 9113"| E
    PR -->|"Scrape 9464"| A
    PR -->|"Discover Pod addresses"| D
    PR -->|"Scrape each Pod on 9464"| P
    GR -->|"PromQL"| PR
    M["Metrics Server"]
    H["CPU-based HPA: 3-5 Pods"]
    DEP["Product Deployment"]
    M -->|"CPU usage through metrics API"| H
    H -->|"Desired replica count"| DEP
    DEP -->|"Creates / replaces Pods"| P
```

Prometheus is for observability; Kubernetes HPA uses resource metrics supplied by Metrics Server, not the Prometheus dashboard. The HPA target is 50% CPU utilization relative to requested CPU, with a minimum of three and maximum of five replicas. Readiness controls endpoint eligibility; Deployments replace failed Pods and support rolling restarts. These mechanisms do not make the single physical host or single database instance highly available.

## Compose versus Kubernetes

| Concern | Docker Compose | Kubernetes |
|---|---|---|
| Browser entry | Frontend localhost:3000, API localhost:8080 | Traefik Ingress forwarded to localhost:8080 |
| Catalog routing | Nginx round-robin to replica DNS addresses | Nginx to stable ClusterIP; Service selects ready Pod connections |
| Replica management | Compose scale of three | Deployment of three; optional HPA 3-5 |
| Schema initialization | Dedicated product schema job plus existing service startup initialization | Three schema Jobs and one seed Job |
| Persistence | Named Docker volumes | Separate PVCs in ecommerce-k8s; not a shared database with Compose |
| Monitoring | Prometheus discovers product replica addresses | Headless Service DNS discovers product Pod addresses |
| Payment | Default unpaid demo | Default unpaid demo; opt-in sandbox patch |

The shared API budget is 60 requests/second with burst 80; authentication POSTs also have a 30/minute budget with burst 12. This is a local Nginx peer-IP policy, not a distributed per-account rate limiter. Behind Traefik, requests may share the proxy peer's budget. The benchmark-only gateway has a separate scope and does not disable these normal gateway limits.

## Reliability boundaries

The application has demonstrated catalog replica failover, service discovery after changes, conditional inventory writes, replay-safe payment transitions in controlled scenarios, and event delivery to MailHog. No claim is made of exactly-once messaging, lossless event publishing, zero downtime for all requests, multi-node redundancy or production readiness. In particular, failure between local database commits, external Stripe calls and RabbitMQ publication can require manual reconciliation. Consult the individual phase results for measurements and test conditions.
