# Phase 11 - AWS EC2 deployment (in progress)

## Scope

Deploy the existing Docker Compose application on a dedicated Ubuntu x86-64
EC2 instance within the user's AWS Free plan credits. Do not migrate the
local Compose/Kubernetes databases. Start with private, SSH-tunneled demo
checkout; a public HTTPS endpoint is a separate decision and is not yet
verified. The AWS Free plan is time/credit limited, not permanent hosting.

## Cloud configuration

Use the base Compose file plus `docker-compose.cloud.yml` on EC2, with
Docker Compose >= 2.24.4. The override removes host bindings for PostgreSQL,
MongoDB, Redis and RabbitMQ and binds the storefront, API gateway, MailHog,
Prometheus and Grafana to loopback only. It retains three product replicas
and the existing API routing. All payment processing is disabled (demo only).
Random credentials are generated on the instance in an ignored, mode-600
`.env.cloud.local` file. Do not print, share, commit or regenerate these
credentials against existing volumes. The base local configuration and
Kubernetes manifests are unchanged.

Initial security group: SSH TCP 22 from the user's current public IP only.
No other inbound rules, no Elastic IP, managed database or AWS load balancer.
Use an SSH key kept outside the repository. Access through SSH forwarding
instead of exposing HTTP or database ports to the internet. The browser uses
the same localhost:3000 and localhost:8080 URLs as local Compose.

## Planned server setup (execute only on the dedicated EC2 VM)

From the transferred project root on EC2, after Docker and Compose are installed:

```bash
bash scripts/cloud-init-secrets.sh
docker compose --env-file .env.cloud.local -p ecommerce-cloud -f docker-compose.yml -f docker-compose.cloud.yml config --quiet
docker compose --env-file .env.cloud.local -p ecommerce-cloud -f docker-compose.yml -f docker-compose.cloud.yml up -d --build
```

Seed only the fresh cloud database once, after the product containers are
healthy. Test through temporary SSH forwards and inspect service status.
Do not use down -v or remove the instance/storage without explicit approval.
When work pauses, stop the instance from the AWS console; storage may
continue consuming credits and the public IPv4 address can change on restart.

## Verification status

Local static Compose rendering using non-secret validation-only inputs passed:
all five intended host ports are bound only to 127.0.0.1; no database/broker
ports are published; three product replicas remain configured; checkout is
demo and shared JWT credentials are consistent. Runtime smoke, remote
deployment, SSH, DNS and HTTPS have not yet been tested.
