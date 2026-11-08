# Distributed E-Commerce Platform

A full-stack e-commerce application extended into a locally verified distributed-systems portfolio project. It combines independent backend services, an Nginx API gateway, replicated catalog servers, event-driven notifications, transactional inventory allocation, Stripe sandbox checkout, and Kubernetes orchestration.

**Scope:** developed and tested locally on Docker Desktop, and deployed and smoke-tested on a single AWS EC2 instance via private SSH tunnels. Real-money payments, public HTTPS hosting and production-grade availability are not claimed.

## Architecture

```mermaid
flowchart TB
    B["Browser"]
    T["Traefik Ingress"]
    S["Stripe sandbox"]
    CLI["Local Stripe CLI listener"]
    B -->|"localhost:8080"| T
    B -->|"Hosted Checkout"| S
    S -.->|"Test events"| CLI
    CLI -->|"Signed webhook via Ingress"| T
    subgraph K["Local Kubernetes - ecommerce-k8s"]
        F["Next.js frontend"]
        G["Nginx API gateway"]
        A["Auth service"]
        O["Order service"]
        PS["Product ClusterIP Service"]
        P1["Product Pod 1"]
        P2["Product Pod 2"]
        P3["Product Pod 3"]
        R["RabbitMQ"]
        N["Notification worker"]
        M["MailHog"]
        PG[("PostgreSQL: auth, products, orders DBs")]
        MG[("MongoDB: reviews and notifications")]
        RC[("Redis: catalog cache")]
        G -->|"/api/auth"| A
        G -->|"/api/catalog"| PS
        G -->|"/api/order"| O
        O -->|"Fresh reads and private inventory API"| PS
        PS --> P1
        PS --> P2
        PS --> P3
        A --> PG
        O --> PG
        P1 --> PG & MG & RC
        P2 --> PG & MG & RC
        P3 --> PG & MG & RC
        O -->|"Order events"| R
        R --> N
        N --> MG
        N --> M
    end
    T -->|"/"| F
    T -->|"/api, /health"| G
    O -->|"Checkout Session API"| S
```

The three product Pods share catalog state in PostgreSQL and Redis, rather than maintaining independent inventories. Each PostgreSQL-backed service owns a separate logical database in the same local PostgreSQL instance. MongoDB stores review and notification documents. The diagram combines the two product Service ports into one logical node; see [architecture details](docs/architecture.md) for the private inventory port, payment flow, monitoring and deployment differences.

## Engineering contributions

| Phase | Contribution | Verified outcome |
|---|---|---|
| [1. Baseline](docs/phase-1-baseline.md) | Stabilized APIs, seed data, validation, demo checkout and regression scripts | 80 products, 8 categories; authentication, catalog, admin, orders and notifications tested |
| [2. Gateway](docs/phase-2-api-gateway.md) | Nginx reverse proxy, API prefixes, frontend migration | 15 smoke and 41 functional checks via gateway |
| [3. Scaling](docs/phase-3-horizontal-scaling.md) | Three product replicas, round-robin routing, bounded read recovery | 210/210 catalog requests in final controlled fault trials |
| [4. Rate limits](docs/phase-4-rate-limiting.md) | Shared API budget and stricter auth POST budget | HTTP 429, recovery and spoofed-header tests passed |
| [5. Benchmarks](docs/phase-5-performance-benchmarking.md) | Repeatable k6 workload, cache and replica comparisons | 327,744 valid responses in 16 measured trials; zero observed errors |
| [6. Observability](docs/phase-6-monitoring-observability.md) | Prometheus, Grafana, per-replica metrics, Nginx exporter | Seven Compose scrape targets and dashboard/metric checks passed |
| [7. Concurrency](docs/phase-7-optimistic-concurrency-control.md) | Version-checked edits, atomic inventory reservation and idempotent release | Six competing orders for two units: two successes, four conflicts, zero remaining stock |
| [8. Kubernetes](docs/phase-8-kubernetes-deployment.md) | Deployments, Services, probes, PVCs, Jobs, Ingress, Secrets and HPA | 73/73 catalog probes across scaling, Pod replacement and rolling restart; HPA 3 to 5 to 3 |
| [9. Payments](docs/phase-9-stripe-test-payments.md) | Stripe sandbox Checkout, signed webhooks, payment-aware cancellation and replay protection | 18 unit tests; USD 85.99 test payment; decline, cancellation and four webhook replays verified |
| [10. Documentation](docs/architecture.md) | Architecture and reproducible portfolio documentation | Phase evidence, diagrams and known limitations recorded |
| [11. AWS deployment](docs/phase-11-aws-deployment.md) | Ubuntu EC2, isolated Compose configuration and private SSH access | 24 functional API checks, 30/30 catalog requests across three replicas, successful unpaid checkout and notification |

## Performance results

Local Docker Compose catalog-only workload at 30 virtual users. Each row is the mean of two measured trials; p95 is the mean of each trial's p95, not a pooled percentile.

| Product replicas | Catalog cache | Successful requests/s | p95 latency |
|---:|---|---:|---:|
| 1 | Bypass | 302.04 | 121.56 ms |
| 3 | Bypass | 669.32 | 92.50 ms |
| 1 | Warm Redis | 1,742.99 | 23.86 ms |
| 3 | Warm Redis | 3,517.07 | 13.73 ms |

- **2.02x throughput and 42.5% lower p95** when scaling from one to three warm-cache replicas.
- **5.25x throughput and 85.2% lower p95** with warm Redis versus cache bypass at three replicas.
- Test environment: one Docker host, 16 available CPUs, approximately 7.57 GiB VM memory; k6 closed workload on four fixed catalog pages. A private benchmark gateway was used; the normal gateway rate limits remained enabled.
- Separate Kubernetes HPA experiment: 73,274 completed HTTP requests, zero HTTP errors, p95 67.57 ms, approximately 610 completed requests/s. The load generator dropped 70,775 scheduled iterations when it reached its 50-VU ceiling. This is an autoscaling demonstration, not a sustained offered-load capacity claim.

[Benchmark methodology](docs/phase-5-performance-benchmarking.md) | [Raw k6 results](benchmarks/results/20261226-010126-matrix-43102e/) | [HPA experiment](docs/phase-8-kubernetes-deployment.md)

## Technology stack

| Layer | Technologies |
|---|---|
| Frontend | Next.js, TypeScript, Tailwind CSS, shadcn/ui |
| Backend | Node.js, Express, TypeScript, JWT, Prisma, Mongoose |
| Storage | PostgreSQL, MongoDB, Redis |
| Messaging and payments | RabbitMQ, Stripe Checkout (sandbox), MailHog |
| Networking and orchestration | Nginx, Docker Compose, Kubernetes, Traefik, Kustomize |
| Observability and testing | Prometheus, Grafana, k6, PowerShell regression scripts, Node test runner |
| Upstream integrations | Cloudinary, Resend, GitHub Actions workflows (not part of the verified local deployment) |

## Run locally

Run commands in PowerShell from the root of **this extended repository**, with Docker Desktop running in Linux container mode. Do not clone the original upstream repository expecting these additions. Choose one deployment mode at a time.

### Option A: Docker Compose (unpaid demo)

On a fresh installation:

```powershell
docker compose up --build -d
docker compose exec -T product-service npm run seed
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\baseline-smoke.ps1 -ExpectSeed -ViaGateway
```

The seed upserts catalog records, including price and stock. Run only on a fresh catalog or after reviewing the changes. Subsequent starts can use `docker compose up -d --no-build`.

| Endpoint | Address |
|---|---|
| Storefront | http://localhost:3000 |
| API gateway | http://localhost:8080 |
| Grafana | http://localhost:3001 |
| Prometheus | http://localhost:9090 |
| MailHog | http://localhost:8025 |

Application backend ports are internal. Some Compose infrastructure ports are published for local development; this configuration is not intended for internet exposure. The default Compose credentials are local-development values only.

### Option B: Local Kubernetes (Docker Desktop)

Enable Kubernetes using the single-node kubeadm provisioning method. Ensure the `docker-desktop` node is Ready and build the Compose application images from this checkout before the first Kubernetes deployment. The cluster uses those local images rather than a remote registry. Keep the Compose project name `ecommerce-microservices` (the default when the repository directory has that name), because the Kubernetes manifests reference images with that prefix.

```powershell
kubectl --context docker-desktop get nodes
docker compose build
docker compose stop
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase8-deploy.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase8-smoke.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase8-ingress.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase8-monitoring.ps1
```

Allow several minutes for the first deployment. Kubernetes creates its own persistent storage and seeds its own catalog; Compose data is not migrated or deleted. On an existing healthy deployment, skip initialization and simply restart Docker Desktop if needed, then run the following port forward:

```powershell
kubectl --context docker-desktop -n ecommerce-k8s port-forward svc/ingress-controller 8080:80 --address 127.0.0.1
```

Keep the terminal open and visit **http://localhost:8080** (both storefront and API). Ctrl+C ends only that port forward. Read [Phase 8](docs/phase-8-kubernetes-deployment.md) for optional resilience/HPA experiments, Grafana access, and configuration.

### Option C: AWS EC2 (private demo deployment)

The same application was deployed on an Ubuntu 24.04 LTS x86-64 EC2 instance (m7i-flex.large, 2 vCPUs, 8 GiB RAM, 40 GiB gp3). The cloud Compose override isolates database and broker ports, uses generated credentials, and keeps the storefront and API accessible only through SSH forwarding. See [Phase 11](docs/phase-11-aws-deployment.md) for deployment commands, verified results and cleanup guidance. No permanent public URL is provided; the AWS Free plan is credit/time limited.

### Optional: Stripe sandbox checkout

Checkout is unpaid demo by default. For sandbox payments, follow [Phase 9](docs/phase-9-stripe-test-payments.md) to configure the Stripe CLI, selected sandbox, and masked secret-key prompt. Keep the Ingress port forward active and run the local signed-webhook listener in another terminal. Never commit or share secret keys.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase9-configure-stripe.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase8-smoke.ps1 -ExpectStripe
```

The opt-in patch applies to Kubernetes only; reapplying the base manifests may restore demo mode. Avoid mode changes while test payments are pending.

## API entry points

Requests below are relative to the gateway at `http://localhost:8080`.

| Method | Public route | Access |
|---|---|---|
| GET | /health | Public |
| POST | /api/auth/register, /api/auth/login | Public |
| GET | /api/auth/me | JWT |
| GET | /api/catalog/products, /api/catalog/categories | Public |
| GET | /api/catalog/products/:id | Public |
| POST, PUT | /api/catalog/products (PUT includes /:id) | Admin |
| GET | /api/order/checkout/config | Public |
| POST, GET | /api/order/orders | JWT |
| GET | /api/order/orders/:id | Owner/admin |
| POST | /api/order/orders/:id/payment | Owner, sandbox |
| POST | /api/order/orders/:id/payment/cancel | Owner, sandbox |
| POST | /api/order/webhook/stripe | Stripe signature |

The private inventory listener and metrics listeners are not routed publicly through Nginx. See service route files for the full API.

## Repository map and verification

- `frontend/` - storefront, cart, auth and checkout UI
- `auth-service/`, `product-service/`, `order-service/`, `notification-service/` - service code and schemas
- `nginx/`, `docker-compose.yml` - gateway and Compose configuration
- `k8s/` - deployment, job, ingress, monitoring and HPA manifests
- `monitoring/` - Grafana dashboard and Prometheus configuration
- `benchmarks/` - k6 scripts, raw summaries and CSVs
- `scripts/` - phase-specific deployment and regression utilities
- `docs/` - architecture, measured evidence, reproduction steps and limitations

For functional regression on Compose in demo mode:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\baseline-functional.ps1 -CreateTestUser -VerifyOrderSafety -VerifyDemoCheckout -VerifyAdmin -ViaGateway
```

This opt-in test creates synthetic users, orders and an out-of-stock product fixture. Use local test data only. See each phase document before running write tests or load experiments.

## Known limitations

- Single-node local Kubernetes and single-instance databases/broker: Pod recovery is not multi-node or database high availability.
- Local port forwards and development secrets; public TLS, production identity/network isolation, backup/restore and multi-client rate limiting behind trusted proxies remain deployment work.
- Cross-service inventory and order changes have no distributed transaction or automatic crash reconciliation. Separate order-creation requests lack request-level idempotency.
- RabbitMQ publication is best-effort; no transactional outbox or exactly-once delivery guarantee.
- Stripe sandbox only: live payments, refunds and durable webhook recovery after listener downtime are not implemented.
- Benchmarks describe specific local catalog workloads, not production capacity or checkout throughput. EC2 verification covers a private single-host deployment; public HTTPS, multi-node cloud deployment and upstream CI/CD workflows have not been verified.
