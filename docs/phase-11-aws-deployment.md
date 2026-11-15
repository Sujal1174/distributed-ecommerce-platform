# Phase 11 - AWS EC2 deployment

Status: private EC2 deployment and end-to-end smoke tests verified on
28 December 2026. Public HTTPS hosting and cloud Stripe payments are not
part of this verification.

## Scope and infrastructure

A dedicated Ubuntu 24.04 LTS x86-64 EC2 instance in Mumbai (ap-south-1),
m7i-flex.large (2 vCPUs, 8 GiB RAM), with a 40 GiB gp3 EBS root volume.
Docker Engine 29.10.2 and Docker Compose v5.8.1 were installed from Docker's
APT repository; the hello-world container ran successfully. The host reported
7.6 GiB RAM and approximately 36 GiB available disk before deployment.

The AWS Free plan uses credits and has a time limit; it is not an always-free
hosting guarantee. No permanent public URL or production high availability
is claimed. No existing local Compose or Kubernetes data was migrated.

## Cloud configuration

Use the base Compose file plus `docker-compose.cloud.yml` on EC2, with
Docker Compose >= 2.24.4. The override removes host bindings for PostgreSQL,
MongoDB, Redis and RabbitMQ and binds the storefront, API gateway, MailHog,
Prometheus and Grafana to loopback only. It retains three product replicas.
Payment processing is disabled (unpaid demo only). Random credentials are
generated on the instance in an ignored, mode-600 `.env.cloud.local` file.
Do not print, share, commit or regenerate these credentials against populated
volumes. Base local configuration and Kubernetes manifests are unchanged.

Security group: SSH TCP 22 restricted to the client's current public IPv4
address (/32). No HTTP/HTTPS inbound rule, Elastic IP, managed database or
AWS load balancer is required for this private deployment. Use a restricted
SSH private key file kept outside the repository. The initial IPv6-only
security rule caused an IPv4 SSH timeout and was replaced with a scoped IPv4
rule; the Windows SSH key ACL also needed tightening before login succeeded.

## Reproduce on a new dedicated EC2 VM

Install Docker Engine and Compose using
[Docker's Ubuntu APT instructions](https://docs.docker.com/engine/install/ubuntu/).
Use Git archive from the committed project and SCP to transfer source files;
do not copy local credentials, dependencies or database volumes. Extract into
a fresh project directory on the instance, then run:

```bash
cd ~/ecommerce-microservices
bash scripts/cloud-init-secrets.sh
dc() {
    sudo docker compose --env-file .env.cloud.local \
        -p ecommerce-cloud -f docker-compose.yml -f docker-compose.cloud.yml "$@"
}
dc config --quiet
dc --parallel 2 build auth-service product-service order-service notification-service frontend
dc up -d --no-build
dc ps -a
```

Allow several minutes for the first build. The product schema job must
complete successfully; all three product replicas should become healthy.
Seed only a new empty catalog:

```bash
# Confirm pagination.total is zero before seeding.
curl -fsS 'http://127.0.0.1:8080/api/catalog/products?limit=1'
dc exec -T product-service npm run seed
```

The observed seed created eight categories and 80 products, invalidating one
Redis catalog key. The six named Docker volumes are separate from local data.

On the client computer, keep Docker Desktop/local port forwards stopped and
open an SSH tunnel (replace the key path and EC2 public IP with your values):

```powershell
ssh -N -T -o ExitOnForwardFailure=yes `
    -i "$HOME\Downloads\ecommerce-ec2.pem" `
    -L 127.0.0.1:3000:127.0.0.1:3000 `
    -L 127.0.0.1:8080:127.0.0.1:8080 `
    -L 127.0.0.1:8025:127.0.0.1:8025 `
    ubuntu@EC2_PUBLIC_IP
```

Keep the tunnel running. Browse localhost:3000, which now serves the EC2
frontend through the tunnel. The API and MailHog are forwarded on 8080 and
8025 respectively. From another local PowerShell terminal, run the subset
of baseline functional tests that does not require access to a local Docker
daemon:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\baseline-functional.ps1 -CreateTestUser -VerifyOrderSafety -ViaGateway
```

On the EC2 server, run the dedicated smoke test from the project root.
It creates one synthetic account and unpaid demo order and retains them
as evidence. Do not run on a real customer database.

```bash
python3 -u scripts/phase11-cloud-smoke.py
```

## Observed results

- Five application images built in approximately 173 seconds; all 16 expected
  long-running containers started, and the product schema job exited 0.
- Three product replicas and the Nginx gateway were healthy. The published
  storefront, gateway, MailHog, Grafana and Prometheus ports were loopback-only;
  database and broker ports were not published.
- All 24 functional checks via the SSH tunnel passed, covering pagination,
  product reads, search/filter/sort, authentication/profile/refresh, protected
  fields, JWT cross-service authentication and checkout validation.
- Cloud storefront HTTP 200, gateway health and demo/SMTP preflight passed.
- All 30 catalog requests succeeded, distributed 10/10/10 across three
  distinct upstreams with no observed retry or recovery-path response.
- Seven Prometheus targets were healthy (including three product replicas);
  Grafana database health passed.
- Successful synthetic unpaid demo order, inventory reservation retained,
  stock decreased by one and version increased by one; owner lookup passed.
- RabbitMQ order-created notification reached the synthetic recipient in
  MailHog within the bounded observation window.

These are private single-instance cloud results, not public availability,
production load testing, TLS or multi-node fault tolerance claims. Stripe
sandbox checkout remains verified only in the local Kubernetes environment.

## Optional private Stripe sandbox configuration

The cloud overlay defaults to demo mode. An additional opt-in
`docker-compose.cloud-stripe.yml` overlay enables test-only Stripe checkout
without rebuilding application images. Keep the SSH tunnel active and use
the same Stripe CLI sandbox account as the dashboard secret key.

Transfer the overlay and `scripts/cloud-init-stripe.sh` to the corresponding
paths on EC2. From the Windows repository root, use the masked prompt:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase11-configure-cloud-stripe.ps1 -Ec2Host EC2_PUBLIC_IP
```

This verifies the sandbox account against the Stripe API, obtains the CLI
signing secret and supplies both credentials via SSH stdin. The EC2 helper
stores them in an ignored mode-600 `.env.stripe.local` file without printing
the values or overwriting existing credentials. Do not commit this file.

Keep the Stripe CLI listener running on Windows in another terminal:

```powershell
stripe listen --events "checkout.session.completed,checkout.session.expired" --forward-to http://127.0.0.1:8080/api/order/webhook/stripe
```

From the EC2 project root, activate the opt-in configuration:

```bash
sudo docker compose --env-file .env.cloud.local --env-file .env.stripe.local \
    -p ecommerce-cloud -f docker-compose.yml -f docker-compose.cloud.yml \
    -f docker-compose.cloud-stripe.yml up -d --no-deps --no-build order-service
curl -fsS http://127.0.0.1:8080/api/order/checkout/config
```

Check that the mode is stripe before attempting a test payment. Browser
return URLs use localhost:3000 through the tunnel; webhook forwarding uses
localhost:8080 through the same tunnel. Run only one environment's Stripe
listener at a time. Finish or explicitly cancel pending sandbox orders before
stopping the listener or changing configuration.

Verified: Compose overlay validation, PowerShell syntax, sandbox key/account
authentication and secure EC2 credential transfer. A successful EC2-hosted
Stripe payment has not been recorded in the verification results; only the
local Kubernetes sandbox payment and EC2 demo checkout are confirmed.

## Pause and cleanup

Close the SSH tunnels with Ctrl+C. Exit the Ubuntu shell. Stop the EC2
instance in the AWS Console when not testing and confirm its state is
Stopped. Closing SSH alone does not stop the instance. Stopping compute
does not remove EBS storage; it can continue consuming credits. An
automatically assigned public IPv4 address can change when restarting.
Do not terminate the instance or delete its volumes without explicit
approval and a backup of any data worth retaining.
