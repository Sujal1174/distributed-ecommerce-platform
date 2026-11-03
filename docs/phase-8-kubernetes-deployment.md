# Phase 8 — Local Kubernetes deployment

Status: Docker Desktop cluster preflight verified on 26 December 2026:
one Ready node (v1.36.1, docker runtime), default hostpath StorageClass,
healthy system Pods, 16 CPUs and approximately 7.6 GiB virtual-machine memory.
Core workload deployment verified: all eleven Deployments rolled out, all
thirteen application/infrastructure Pods were Running and Ready, four PVCs
were Bound, and all four schema/seed Jobs completed. A PowerShell argument
expansion issue affected only the final inventory display; corrected without
redeploying. End-to-end HTTP and demo-order verification passed: 80 products,
eight categories, successful private route protections, 30/30 gateway requests
distributed as 12/10/8 across three Pods, JWT cross-service authentication,
unpaid order allocation (stock decremented once, version incremented), and
owner order lookup. The initial email check timed out at 30 seconds; logs
confirmed the event was published/consumed immediately and SMTP completed
approximately 30 seconds later. A read-only MailHog API check confirmed the
existing order email. The smoke test now waits up to 90 seconds. The cause
of the observed SMTP delay is not yet established.

## Scope and architecture

The local Kubernetes environment is in namespace `ecommerce-k8s`. It is an
independent installation, not a migration of the Docker Compose databases.
Pause Compose before deployment to avoid resource pressure and host-port
conflicts; no Compose containers or volumes are deleted.

- Five single-instance infrastructure deployments: PostgreSQL, MongoDB, Redis,
  RabbitMQ and MailHog. The four data stores have separate named PersistentVolumeClaims
  and use Recreate to avoid concurrent writers to the same local volume.
- Three independent Prisma schema Jobs (auth, product, order), followed by
  an idempotent product seed Job. The product seed initializes 80 products in
  the Kubernetes database; existing Compose data is not read or changed.
- Four backend Deployments, Next.js frontend and Nginx gateway; product has
  three replicas. Application Deployments have rolling-update strategy,
  bounded CPU/memory requests and limits, and startup/readiness/liveness probes.
- ClusterIP Services expose internal network endpoints; Kubernetes routes
  new connections to ready product Pods. Nginx retains Phase 4 rate limits,
  path routing and safe read recovery, adapted to stable Service DNS names.
  Nginx's upstream header now identifies the Service rather than a Pod.
- A Kustomize-generated ConfigMap contains Nginx configuration. A one-time
  locally generated Secret holds randomly generated database credentials,
  JWT secrets and the private inventory token. No secret values are checked
  into Git. Kubernetes Secret base64 encoding is not encryption.
- App images reuse the five already-built Compose images with
  imagePullPolicy Never; no registry or paid infrastructure is necessary
  for this Docker Desktop kubeadm cluster.

## Step 8B — Core deployment

Run in PowerShell at the repository root:

```powershell
docker compose stop
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase8-deploy.ps1
```

The script pins the docker-desktop context, confirms a Ready node and a stopped
Compose stack, verifies existing local images, prepares Secrets without
rotating existing credentials, deploys infrastructure, waits for initialization
Jobs and then deploys the application. It may take several minutes. It is
safe to re-run after a successful deployment; completed Jobs remain completed.
If a Job fails, inspect its logs and resolve the failure before retrying it.
There is no automatic deletion of Pods containing persistent data or PVCs.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase8-smoke.ps1 -CreateTestOrder
```

The smoke script starts temporary loopback-only port forwards, verifies
service endpoints, UI, API, authentication protections, catalog and demo mode,
then measures distribution of 30 requests by reading the per-Pod counters
directly. Unlike Compose round-robin, Kubernetes Service distribution is not
expected to be exactly equal. The optional synthetic checkout creates one
new user and one unpaid order, consumes one unit of Kubernetes-seeded stock,
and verifies the RabbitMQ-to-MailHog event. It stops only the port forwards
it started. No real payments or outgoing emails are used.

To access the storefront manually, run these in separate PowerShell terminals:

```powershell
kubectl --context docker-desktop -n ecommerce-k8s port-forward svc/frontend 3000:3000 --address 127.0.0.1
kubectl --context docker-desktop -n ecommerce-k8s port-forward svc/api-gateway 8080:80 --address 127.0.0.1
```

Open http://localhost:3000. Stop port forwards with Ctrl+C when done.
For immediate troubleshooting:

```powershell
kubectl --context docker-desktop -n ecommerce-k8s get pods,pvc,jobs
kubectl --context docker-desktop -n ecommerce-k8s get events --sort-by=.lastTimestamp
```

## Step 8C — Kubernetes monitoring

Monitoring deployment and verification passed. Deploy Prometheus,
Grafana and the Nginx exporter with separate monitoring PVCs. A headless
product-metrics Service returns the ready product Pod IPs, so Prometheus can
scrape each replica independently. The existing Phase 6 Grafana dashboard and
provisioning configuration are reused through Kustomize; a separate generated
Grafana Secret avoids committing credentials.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase8-monitoring.ps1 -VerifyNotifications
```

The script deploys the monitoring stack and runs the Phase 6 HTTP/metrics and
Grafana verification via temporary local port forwards. No new test order is
created. The notification worker counters are from the already verified order.
To open Grafana manually, port-forward its Service to localhost:3001 (separate
terminal); the admin password is stored in Secret grafana-credentials.
All monitoring endpoints stay ClusterIP-only. The dashboard retains its Phase 6
limitations (process-level CPU/memory, not complete Pod/host resource metrics).

Verified: all three monitoring Deployments rolled out, both additional PVCs
were Bound, the Prometheus config passed promtool validation, all seven
scrape targets were healthy including all three product Pods, counters and
histograms increased after 12 catalog requests, private metrics routes returned
404, the prior order ack/email counters were positive, and the Grafana dashboard
and datasource were verified through the API. Individual panels were not
visually inspected.

## Step 8D — Controlled orchestration experiment

Locally verified. Starting with three replicas,
scale product-service to five Pods, observe five ready endpoints and five
Prometheus targets, delete only one stateless product Pod, verify a new UID
replaces it, trigger a rolling restart using the same image, verify all previous
Pod UIDs have been replaced, then return to three replicas. The script performs
read-only catalog probes during each transition, checks Prometheus discovery
against current Pod IPs and reports actual successful/failed request counts.
It attempts to restore the original replica count even on failure.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase8-resilience.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase8-smoke.ps1
```

This is a bounded local demonstration of Kubernetes reconciliation/rolling
replacement, not a guarantee of zero downtime for all workloads or a test
of a newly built application image. It never deletes stateful Pods or PVCs.

Actual results: 11/11 catalog probes succeeded while scaling 3 to 5, 11/11
while replacing a deleted product Pod, 41/41 during rolling restart, and
10/10 while returning to three replicas (73/73 total). Prometheus discovered
the correct live target set at each stage. Post-experiment smoke checks passed
with 30/30 requests distributed across the three new Pods (12/12/6).

## Step 8E — Ingress

Locally verified. A local Traefik Ingress controller
watches only the ecommerce namespace, with a namespace Role and read-only
cluster access for IngressClass/Node discovery. It routes /api and /health
to Nginx, and / to the existing Next.js frontend. No backend or database
port is exposed. The Traefik Service is ClusterIP; port-forward to localhost
for verification or browsing. This preserves the frontend's existing baked
localhost:8080 API URL. See the
[Traefik Ingress provider documentation](https://doc.traefik.io/traefik/reference/install-configuration/providers/kubernetes/kubernetes-ingress/).

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase8-ingress.ps1
```

For manual access after verification:

```powershell
kubectl --context docker-desktop -n ecommerce-k8s port-forward svc/ingress-controller 8080:80 --address 127.0.0.1
```

Open http://localhost:8080 for both frontend and API. This is not a public
cloud load balancer or TLS-enabled production endpoint. Because Nginx
limits by its immediate peer IP, behind Traefik the budget is shared by the
Ingress controller's connections. A trusted proxy/real-client-IP policy
would be needed before claiming separate per-client limits in a public
deployment.

All Ingress routing checks passed: frontend and health/catalog/checkout
configuration returned 200, protected auth/order endpoints returned 401,
and metrics, private inventory and unknown routes returned 404. No backend
Service was exposed outside the cluster.

## Step 8F - Horizontal Pod Autoscaler

Runtime verification passed on 26 December 2026. The HPA uses the
Kubernetes resource metrics API provided by Metrics Server v0.8.1, separate
from Prometheus. It targets 50% average CPU utilization relative to the
product Pods' 150m CPU requests, with a minimum of three and maximum of five
replicas. A 60-second scale-down stabilization window is chosen for this
bounded local demonstration.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase8-hpa.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase8-smoke.ps1
```

The script installs Metrics Server if needed, waits for the API and baseline
CPU measurements, then creates a bounded k6 Job with a target arrival rate of
1200 requests/second for 120 seconds. The load uses the internal product
Service for read-only catalog requests; public gateway rate limits are
unchanged. This is an autoscaling experiment, not a throughput benchmark.
The script records observed CPU utilization, desired and ready replicas, k6
results and HPA events, and expects automatic scale-up followed by return to
three replicas. The completed Job is retained for inspection. HPA remains
enabled after the test; the earlier manual scaling experiment requires it to
be disabled first.

### Observed results

| Measurement | Observed value |
| --- | ---: |
| Initial CPU utilization (relative to CPU requests) | 12% |
| Peak CPU utilization | 186% |
| Initial / maximum / final ready replicas | 3 / 5 / 3 |
| Successful HTTP 200 requests | 73,274 |
| HTTP failures | 0 |
| Achieved request rate (whole run) | 609.85/s |
| Mean HTTP latency | 21.23 ms |
| p95 HTTP latency | 67.57 ms |
| Dropped k6 iterations | 70,775 |

The HPA events recorded automatic rescaling to five Pods because CPU exceeded
the target, and then to three because metrics fell below target. Three ready
Pods remained after the load, with CPU back at 12%. HPA current-replica status
temporarily lagged the Deployment's ready count during the final transition.
The subsequent smoke test passed, including all 30 catalog requests spread
across the three remaining Pods (10/9/11), 80 products, eight categories,
protected routes, frontend and gateway health, and unpaid demo checkout mode.

The k6 50-VU ceiling caused dropped iterations, so the offered 1200/s rate
was not achieved. Zero HTTP errors applies only to the 73,274 executed
requests, not to all scheduled iterations. This run confirms CPU-driven
autoscaling, not maximum sustainable throughput or zero errors under every
workload.

For Docker Desktop only, the known Metrics Server v0.8.1 deployment is patched
with `--kubelet-insecure-tls` to accommodate local kubelet certificates. This
disables kubelet certificate verification and is not suitable for production.
See [Metrics Server](https://github.com/kubernetes-sigs/metrics-server/tree/v0.8.1)
and the [Kubernetes HPA documentation](https://kubernetes.io/docs/tasks/run-application/horizontal-pod-autoscale/).

## Limitations and safety

This is a single-node local learning cluster, not multi-node availability.
Infrastructure is singleton with hostpath persistence, not replicated
or backed up by Kubernetes. The default hostpath StorageClass uses Delete
reclaim policy: do not delete the namespace, PVCs or reset Kubernetes without
explicitly deciding what should happen to the Kubernetes data. Compose volumes
are separate. Do not use docker compose down -v. The readiness/liveness probes
cover listeners and startup state, not comprehensive downstream health.
Production-grade TLS, network policies, secure cloud secrets management,
external payment integration and HA databases are outside this deployment.
