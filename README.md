# E-Commerce Microservices

![CI/CD](https://img.shields.io/badge/CI/CD-GitHub%20Actions-blue)
![Version](https://img.shields.io/badge/version-1.0.0-green)
![License](https://img.shields.io/badge/license-MIT-orange)

A modern, scalable e-commerce platform built with microservices architecture. Each service is independently deployable, has its own database, and communicates via REST APIs and message queuing.

This fork is being stabilized and extended as a distributed-systems portfolio project. The local Docker Compose configuration uses **unpaid demo checkout** and MailHog; it does not process card payments. See [Phase 1 baseline](docs/phase-1-baseline.md) for verified functionality, changes, regression commands and known limitations. Original project: [andrelima28439/ecommerce-microservices](https://github.com/andrelima28439/ecommerce-microservices), MIT license.

Phase 2 introduces a locally verified [Nginx API gateway](docs/phase-2-api-gateway.md) on `http://localhost:8080`, with 15 smoke and 41 functional regression checks passed through the gateway.

Phase 3 implements and locally verifies [horizontal scaling of the product service](docs/phase-3-horizontal-scaling.md) to three replicas, Nginx round-robin load balancing, bounded read recovery, and replica restoration. All 210 catalog requests across the final three controlled fault trials and all 41 functional regression checks succeeded.

Phase 4 implements and locally verifies [gateway rate limiting](docs/phase-4-rate-limiting.md) with a tighter authentication POST budget, shared client-IP API limits, and HTTP 429 responses. All 17 smoke checks, 30 replica-distribution requests, and 41 functional regression checks passed after the change.

Phase 5 completes a [repeatable k6 catalog benchmark](docs/phase-5-performance-benchmarking.md): 327,744 successful measured requests across 16 local trials with zero observed errors. At 30 VUs, three warm-cache replicas averaged 2.02x successful throughput and 42.5% lower mean per-trial p95 latency versus one warm-cache replica. Post-benchmark regression passed 17 smoke checks, 30 distribution requests and 41 functional checks.

Phase 6 implements and locally verifies [Prometheus and Grafana observability](docs/phase-6-monitoring-observability.md), with seven healthy scrape targets, per-replica discovery, backend HTTP and process metrics, catalog cache outcomes, notification outcomes and Nginx status. All 17 smoke checks, 30 distribution requests, 41 functional checks and observability checks passed.

Phase 7 implements and locally verifies [optimistic concurrency control and transactional demo inventory allocation](docs/phase-7-optimistic-concurrency-control.md). Six competing product edits yielded one success and five conflicts; six demo orders competing for two units yielded exactly two orders and four conflicts, with zero remaining stock. Repeated cancellation restored inventory once per order. All 48 functional checks, 17 smoke checks, 30 distribution requests and observability checks passed. Real Stripe allocation and automatic crash reconciliation remain outside the verified scope.

Phase 8 implements and locally verifies a [Kubernetes deployment](docs/phase-8-kubernetes-deployment.md) in an isolated namespace, preserving the existing Compose databases. Core services, monitoring, Ingress, manual scaling, Pod self-healing and rolling restart passed, with 73/73 catalog probes successful during the orchestration experiment. CPU-based autoscaling automatically changed the product Deployment from three to five and back to three ready Pods. The HPA load run completed 73,274 HTTP requests without HTTP errors, but dropped 70,775 scheduled iterations at the load generator's VU ceiling. Final smoke verification passed. Cloud deployment and production-grade availability remain outside the verified scope.

Phase 9 implements and locally verifies [Stripe sandbox checkout](docs/phase-9-stripe-test-payments.md) with hosted payment pages, test-only credentials in a Kubernetes Secret, signature and amount validation, transactional inventory reservation, conditional payment confirmation, and cancellation after provider-confirmed expiry. All 18 unit tests passed. A USD 85.99 sandbox payment and its notification were verified, a declined payment restored stock exactly once after cancellation, and four controlled duplicate webhook replays left order and inventory state unchanged with no additional confirmation emails observed over 60 seconds. Live payments, refunds and automatic crash reconciliation are not implemented; demo checkout remains the default configuration.

---

## Architecture Overview

```mermaid
graph TB
    subgraph "Frontend"
        NEXT[Next.js App<br/>Port 3000]
    end

    subgraph "Application Services"
        AUTH[Auth Service<br/>Port 3001]
        PROD[Product Service<br/>Port 3002]
        ORDER[Order Service<br/>Port 3003]
        NOTIF[Notification Service]
    end

    subgraph "Data Stores"
        PG[(PostgreSQL<br/>Per-service DBs)]
        MONGO[(MongoDB<br/>Products / Notifications)]
        REDIS[(Redis<br/>Cache Layer)]
    end

    subgraph "Infrastructure"
        RABBIT[RabbitMQ<br/>Message Broker]
        STRIPE[Stripe<br/>Payment Gateway]
        MAIL[MailHog<br/>Email Preview]
        CLOUD[Cloudinary<br/>Image Uploads]
    end

    NEXT --> GW[Nginx API Gateway<br/>Port 8080]
    GW --> AUTH
    GW --> PROD
    GW --> ORDER
    ORDER --> PROD

    AUTH --> PG
    PROD --> PG
    PROD --> MONGO
    PROD --> REDIS
    PROD --> CLOUD
    ORDER --> PG
    ORDER --> STRIPE
    ORDER --> RABBIT
    RABBIT --> NOTIF
    NOTIF --> MONGO
    NOTIF --> MAIL
```

---

## Service Interaction Flow

```mermaid
sequenceDiagram
    participant U as Browser
    participant F as Frontend (Next.js)
    participant G as Nginx Gateway
    participant A as Auth Service
    participant P as Product Service
    participant O as Order Service
    participant N as Notification Service
    participant R as RabbitMQ

    U->>F: Browse products
    F->>G: GET /api/catalog/products
    G->>P: GET /products
    P-->>G: Product list
    G-->>F: Product list
    F-->>U: Render catalog

    U->>F: Register / Login
    F->>G: POST /api/auth/register
    G->>A: POST /register
    A-->>G: JWT tokens
    G-->>F: JWT tokens
    F->>U: Store tokens

    U->>F: Add to cart
    F-->>U: Update cart (localStorage)

    U->>F: Checkout
    F->>G: POST /api/order/orders (JWT)
    G->>O: POST /orders (JWT)
    O->>P: Retrieve current price and stock
    P-->>O: Product data
    O->>O: Create order (PostgreSQL)
    Note over O: Demo checkout creates an unpaid order
    O->>R: Publish order.created
    O-->>G: Order created
    G-->>F: Order created
    R->>N: Consume order.created
    N->>N: Send local email via MailHog
    F-->>U: Redirect to order page
```

---

## Database Design

Each service has its own isolated database (separate PostgreSQL databases and/or MongoDB collections).

```mermaid
erDiagram
    User ||--o{ Order : places
    User {
        uuid id PK
        string name
        string email UK
        string password
        enum role
        string avatar
        string phone
        string address
        datetime createdAt
        datetime updatedAt
        string refreshToken
        string resetToken
        datetime resetTokenExp
    }

    Category ||--o{ Product : contains
    Category {
        uuid id PK
        string name UK
        string slug UK
    }

    Product {
        uuid id PK
        string name
        string slug UK
        string description
        float price
        float comparePrice
        string[] images
        int stock
        bool featured
        uuid categoryId FK
        datetime createdAt
        datetime updatedAt
    }

    Order ||--o{ OrderItem : includes
    Order {
        uuid id PK
        string userId
        string customerEmail
        float total
        float subtotal
        float shipping
        float discount
        string status
        string paymentIntentId
        json shippingAddress
        string trackingNumber
        datetime estimatedDelivery
        datetime paidAt
        datetime createdAt
        datetime updatedAt
    }

    OrderItem {
        uuid id PK
        uuid orderId FK
        string productId
        string name
        float price
        int quantity
        string image
    }
```

---

## Tech Stack

| Layer | Technology |
|-------|-----------|
| **Frontend** | Next.js 14, TypeScript, TailwindCSS, shadcn/ui |
| **Auth** | Node.js, Express, JWT, bcrypt, Prisma |
| **Products** | Node.js, Express, Prisma, Mongoose, Redis |
| **Orders** | Node.js, Express, Prisma, Stripe, RabbitMQ |
| **Notifications** | Node.js, RabbitMQ, MongoDB, Resend/MailHog |
| **Databases** | PostgreSQL 16, MongoDB 7, Redis 7 |
| **Message Broker** | RabbitMQ 3 (Management) |
| **Containerization** | Docker & Docker Compose |
| **Email Dev** | MailHog |
| **CI/CD** | GitHub Actions |
| **Image Upload** | Cloudinary |

---

## Getting Started

### Prerequisites

- Node.js 20+
- Docker & Docker Compose
- npm or yarn

### Quick Start (Docker)

```bash
# 1. Clone and enter the project
git clone https://github.com/andrelima28439/ecommerce-microservices.git
cd ecommerce-microservices

# 2. Start everything (10 containers)
docker compose up --build -d

# 3. On a fresh database only, seed sample categories and products
docker compose exec product-service npm run seed

# 4. Access the platform
# Open http://localhost:3000 in your browser
```

The seed uses upserts: running it again can overwrite matching product prices and stock. Do not run it against a populated database without reviewing the changes first. Creating an ordinary account does not grant administrator access.

### Manual Start (without Docker)

Start infrastructure services first (PostgreSQL, MongoDB, Redis, RabbitMQ), then run each service:

```bash
# Auth Service
cd auth-service && npm install && cp .env.example .env && npm run dev

# Product Service
cd product-service && npm install && cp .env.example .env && npm run dev

# Order Service
cd order-service && npm install && cp .env.example .env && npm run dev

# Notification Service
cd notification-service && npm install && cp .env.example .env && npm run dev

# Frontend
cd frontend && npm install && cp .env.example .env && npm run dev
```

---

## Services & Ports

| Service | Container | Port | Host Port | Dependencies |
|---------|-----------|------|-----------|--------------|
| Frontend | `ecommerce-frontend` | 3000 | 3000 | API gateway |
| API Gateway | Compose `api-gateway` | 80 | 8080 (loopback) | Auth, Products, Orders |
| Auth API | `ecommerce-auth` | 3001 | Internal | PostgreSQL |
| Products API | Compose `product-service` (3 replicas) | 3002 | Internal | PostgreSQL, MongoDB, Redis |
| Product schema initialization | Compose `product-schema` (one-shot) | - | Internal | PostgreSQL |
| Orders API | `ecommerce-orders` | 3003 | Internal | PostgreSQL, RabbitMQ |
| Notifications | `ecommerce-notifications` | — | — | RabbitMQ, MongoDB |
| PostgreSQL | `ecommerce-postgres` | 5432 | 5433 | — |
| MongoDB | `ecommerce-mongodb` | 27017 | 27017 | — |
| Redis | `ecommerce-redis` | 6379 | 6380 | — |
| RabbitMQ | `ecommerce-rabbitmq` | 5672 / 15672 | 5672 / 15672 | — |
| MailHog | `ecommerce-mailhog` | 1025 / 8025 | 1025 / 8025 | — |

---

## Environment Variables

### Auth Service
| Variable | Default | Description |
|----------|---------|-------------|
| `DATABASE_URL` | `postgresql://ecommerce:ecommerce123@postgres:5432/ecommerce_auth` | PostgreSQL connection |
| `JWT_SECRET` | `super-secret-jwt-key-change-in-production` | JWT signing key |
| `JWT_REFRESH_SECRET` | `super-secret-refresh-key-change-in-production` | Refresh token key |
| `JWT_EXPIRES_IN` | `15m` | Access token TTL |
| `JWT_REFRESH_EXPIRES_IN` | `7d` | Refresh token TTL |
| `PORT` | `3001` | Service port |
| `FRONTEND_URL` | `http://localhost:3000` | CORS origin |

### Product Service
| Variable | Default | Description |
|----------|---------|-------------|
| `DATABASE_URL` | `postgresql://.../ecommerce_products` | PostgreSQL for categories/products |
| `MONGODB_URI` | `mongodb://ecommerce:ecommerce123@mongodb:27017/ecommerce` | MongoDB for reviews/search |
| `REDIS_URL` | `redis://redis:6379` | Cache |
| `CLOUDINARY_CLOUD_NAME` | — | Cloudinary name |
| `CLOUDINARY_API_KEY` | — | Cloudinary API key |
| `CLOUDINARY_API_SECRET` | — | Cloudinary secret |
| `JWT_SECRET` | `super-secret-jwt-key-change-in-production` | Token verification |
| `PORT` | `3002` | Service port |
| `FRONTEND_URL` | `http://localhost:3000` | CORS origin |

### Order Service
| Variable | Default | Description |
|----------|---------|-------------|
| `DATABASE_URL` | `postgresql://.../ecommerce_orders` | PostgreSQL for orders/items |
| `STRIPE_SECRET_KEY` | `sk_test_placeholder` | Stripe API key |
| `STRIPE_WEBHOOK_SECRET` | `whsec_placeholder` | Stripe webhook secret |
| `RABBITMQ_URL` | `amqp://ecommerce:ecommerce123@rabbitmq:5672` | Message broker |
| `JWT_SECRET` | `super-secret-jwt-key-change-in-production` | Token verification |
| `PORT` | `3003` | Service port |
| `FRONTEND_URL` | `http://localhost:3000` | CORS origin |

### Notification Service
| Variable | Default | Description |
|----------|---------|-------------|
| `RABBITMQ_URL` | `amqp://ecommerce:ecommerce123@rabbitmq:5672` | Message broker |
| `RESEND_API_KEY` | `re_placeholder` | Resend email API key |
| `MONGODB_URI` | `mongodb://ecommerce:ecommerce123@mongodb:27017/ecommerce` | Notification storage |
| `FROM_EMAIL` | `noreply@ecommerce.com` | Sender address |

---

## API Endpoints

### Auth Service (internal port 3001, gateway prefix `/api/auth`)

| Method | Path | Auth | Description |
|--------|------|------|-------------|
| `POST` | `/register` | — | Create account |
| `POST` | `/login` | — | Login (returns JWT) |
| `POST` | `/refresh-token` | — | Refresh access token |
| `GET` | `/me` | Bearer | Get current user |
| `PUT` | `/profile` | Bearer | Update profile |
| `POST` | `/forgot-password` | — | Request reset link |
| `POST` | `/reset-password` | — | Reset with token |

### Product Service (internal port 3002, gateway prefix `/api/catalog`)

| Method | Path | Auth | Description |
|--------|------|------|-------------|
| `GET` | `/products` | — | List products (pagination, search, category filter) |
| `GET` | `/products/:id` | — | Product details |
| `POST` | `/products` | Admin | Create product |
| `PUT` | `/products/:id` | Admin | Update product |
| `DELETE` | `/products/:id` | Admin | Delete product |
| `POST` | `/products/:id/reviews` | Bearer | Add review |
| `GET` | `/categories` | — | List categories |
| `POST` | `/categories` | Admin | Create category |

### Order Service (internal port 3003, gateway prefix `/api/order`)

| Method | Path | Auth | Description |
|--------|------|------|-------------|
| `POST` | `/orders` | Bearer | Create order (checkout) |
| `GET` | `/orders` | Bearer | List user orders |
| `GET` | `/orders/:id` | Bearer | Order details |
| `PUT` | `/orders/:id/status` | Admin | Update status |
| `GET` | `/orders/:id/tracking` | Bearer | Tracking info |
| `POST` | `/webhook/stripe` | — | Stripe webhook |

---

## Frontend Routes

| Path | Description |
|------|-------------|
| `/` | Homepage (search, categories, featured products) |
| `/products` | Full product catalog with filters |
| `/products/[id]` | Product detail page |
| `/cart` | Shopping cart |
| `/checkout` | Checkout (shipping address form) |
| `/auth/login` | Login page |
| `/auth/register` | Registration page |
| `/account` | User profile |
| `/account/orders` | Order history |
| `/account/orders/[id]` | Single order detail |
| `/admin` | Admin dashboard (CRUD products/categories) |

---

## Admin Panel

Access at `http://localhost:3000/admin` after logging in with an admin account.

**Default admin credentials:**
```
Email:    admin@test.com
Password: 123456
```

The admin panel allows:
- Create, edit, and delete products
- Manage categories
- View all orders
- Update order status

---

## Useful Tools

| Tool | URL | Credentials |
|------|-----|-------------|
| MailHog | `http://localhost:8025` | — |
| RabbitMQ Management | `http://localhost:15672` | `ecommerce` / `ecommerce123` |
| Frontend | `http://localhost:3000` | — |
| API gateway health | `http://localhost:8080/health` | - |
| Auth API | `http://localhost:8080/api/auth` | - |
| Products API | `http://localhost:8080/api/catalog` | - |
| Orders API | `http://localhost:8080/api/order` | - |

---

## Docker Compose Architecture

```mermaid
graph LR
    subgraph "Infrastructure Layer"
        PG[PostgreSQL:5433]
        MON[MongoDB:27017]
        RD[Redis:6380]
        RBT[RabbitMQ:5672]
        MH[MailHog:8025]
    end

    subgraph "Application Layer"
        AUTH[Auth:3001]
        PROD[Products:3002 x3]
        ORD[Orders:3003]
        NOTIF[Notifications]
    end

    subgraph "Presentation Layer"
        WEB[Frontend:3000]
    end

    WEB --> GW[Nginx:8080]
    GW --> AUTH
    GW --> PROD
    GW --> ORD
    AUTH --> PG
    PROD --> PG & MON & RD
    ORD --> PG & RBT
    RBT --> NOTIF
    NOTIF --> MON & MH
```

---

## Development

### Prisma Schema Management

Each service manages its own PostgreSQL database via Prisma:

```bash
# After changing a Prisma schema, rebuild:
docker compose up --build -d <service-name>

# Push schema changes directly (inside container):
docker exec ecommerce-auth npx prisma db push --accept-data-loss
```

### Adding a New Service

1. Create a new directory with the service code
2. Add a `Dockerfile` following the existing patterns
3. Add the service to `docker-compose.yml`
4. Expose any necessary ports

### Useful Commands

```bash
# View all container logs (follow)
docker compose logs -f

# View logs for a specific service
docker compose logs auth-service

# Rebuild a single service
docker compose up --build -d order-service

# Reset everything (wipes volumes)
docker compose down -v && docker compose up --build -d

# Access PostgreSQL
docker exec -it ecommerce-postgres psql -U ecommerce -d ecommerce_products

# Access MongoDB
docker exec -it ecommerce-mongodb mongosh -u ecommerce -p ecommerce123
```

---

## Project Structure

```
ecommerce-microservices/
├── auth-service/            # Authentication & user management
│   ├── prisma/             # User/Order schema
│   ├── src/
│   │   ├── controllers/    # Route handlers
│   │   ├── middlewares/     # Auth, error handling
│   │   ├── routes/         # Express routes
│   │   ├── utils/          # Logger, etc.
│   │   └── validators/     # express-validator rules
│   ├── Dockerfile
│   └── entrypoint.sh
│
├── product-service/         # Product catalog & search
│   ├── prisma/             # Category/Product schema
│   ├── src/
│   │   ├── controllers/
│   │   ├── middlewares/
│   │   ├── models/         # Mongoose models (reviews)
│   │   ├── routes/
│   │   └── utils/          # Cloudinary, Redis cache
│   ├── Dockerfile
│   └── entrypoint.sh
│
├── order-service/           # Orders & payments
│   ├── prisma/             # Order/OrderItem schema
│   ├── src/
│   │   ├── controllers/
│   │   ├── middlewares/
│   │   ├── routes/
│   │   └── utils/          # RabbitMQ, Invoice PDF
│   ├── Dockerfile
│   └── entrypoint.sh
│
├── notification-service/    # Email notifications
│   ├── src/
│   │   ├── models/         # Mongoose notification model
│   │   └── services/       # Email sender
│   ├── Dockerfile
│   └── entrypoint.sh
│
├── frontend/                # Next.js application
│   ├── src/
│   │   ├── app/            # Pages (App Router)
│   │   ├── components/     # UI components (shadcn)
│   │   ├── contexts/       # Auth, Cart, Theme
│   │   ├── lib/            # API clients, utilities
│   │   └── types/          # TypeScript types
│   └── Dockerfile
│
├── docker-compose.yml       # Master orchestrator
└── README.md
```

---

## License

MIT
