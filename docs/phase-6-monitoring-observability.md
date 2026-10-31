# Phase 6 — Monitoring and observability

Status: locally implemented and verified on 26 December 2026 (Docker Desktop,
Linux containers). No new database schema or checkout changes.

## Architecture

Prometheus pulls metrics every five seconds. Grafana queries Prometheus using
its provisioned data source. All backend metrics listeners use port 9464 on the
internal Compose network; Nginx exposes its internal status endpoint on 8081 and
the Nginx exporter translates its status into Prometheus metrics.

The product job uses DNS A-record service discovery rather than a single static
service target. Each running replica becomes a separate instance, refreshed
every five seconds. See the
[Prometheus configuration reference](https://prometheus.io/docs/prometheus/latest/configuration/configuration/#dns_sd_config).

| Metric | What it measures |
| --- | --- |
| http_requests_total | Finished Express responses by method, route template and HTTP code |
| http_request_duration_seconds | Histogram of completed HTTP request durations |
| catalog_cache_requests_total | Completed catalog list hit, miss or bypass |
| notification_events_total | RabbitMQ ack/nack results |
| notification_email_deliveries_total | Final SMTP/Resend transport result after existing retries |
| process_cpu_seconds_total, process_resident_memory_bytes | Node process CPU time and resident memory |
| up | Whether Prometheus could scrape an individual target |
| nginx_up, nginx_http_requests_total, nginx_connections_active | Gateway status, request count and active connections |

Counters reset on process restart. PromQL rate/increase account for counter resets;
histogram_quantile estimates p95 rather than calculating an exact percentile.
HTTP labels use Express route templates, not request IDs, query strings,
customers or tokens. Only a bounded set of method and event names is recorded.

## Run and verify (PowerShell, repository root)

```powershell
docker compose up -d --no-deps --build auth-service product-service order-service notification-service
docker compose up -d --no-deps --force-recreate --pull never api-gateway
docker compose up -d --no-deps prometheus grafana nginx-exporter
docker compose exec -T api-gateway nginx -t
docker compose exec -T prometheus promtool check config /etc/prometheus/prometheus.yml
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase6-observability.ps1
```

Prometheus targets: http://localhost:9090/targets (expected seven targets:
one auth, three product, one order, one notification, one Nginx exporter).
Grafana: http://localhost:3001 (local-only, default user admin and password
local-grafana-admin; override via GRAFANA_ADMIN_PASSWORD before first startup).
Open **Dashboards > Ecommerce > E-commerce services**. The dashboard is
provisioned from the repository and contains 15 panels. Keep local credentials
private and replace them for any deployment. Existing Grafana users/passwords
persist in the Grafana volume; changing the environment variable does not reset
an existing password. For the script use the same password via the environment.
Standalone backend processes only start their metrics listener if
METRICS_PORT is set to a valid port.

## Regression and notification verification

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\baseline-smoke.ps1 -ExpectSeed -ViaGateway
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase3-distribution.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\baseline-functional.ps1 -CreateTestUser -VerifyOrderSafety -VerifyDemoCheckout -VerifyAdmin -ViaGateway
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase6-observability.ps1 -VerifyNotifications
```

The functional test retains synthetic fixtures as before. The last observability
check expects at least one order-created ack and successful email transport
since the current notification process started. The functional test separately
verifies receipt in MailHog. The metrics test does not create orders or users.

## Verified local results

- All four backend Docker images built successfully; Nginx and Prometheus
  configuration checks passed.
- All seven Prometheus scrape targets reported healthy, including all three
  distinct product instances. The exporter successfully scraped Nginx.
- Twelve catalog test requests returned HTTP 200; catalog counters, cache hits,
  latency observations, authentication 401 and checkout-config 200 counters
  increased. All three product replicas recorded traffic.
- Public gateway requests to metrics and stub_status endpoints returned 404.
- Backend CPU/memory samples and Nginx request metrics were available.
- Grafana health, provisioned 15-panel dashboard and Prometheus data source
  were verified through the API; individual panels were not visually inspected.
- All 17 baseline smoke checks, 30/30 distribution requests (10 per replica,
  zero retries/recovery responses) and 41 functional regression checks passed.
- After demo checkout, the notification order-created ack and successful email
  transport counters were positive, and the functional test confirmed MailHog
  receipt. All observability checks passed again.

## Scope and limitations

- Nginx OSS stub_status provides aggregate requests/connections, not status-code
  or latency breakdowns. Backend Express metrics do not include gateway-generated
  429/502 responses, and gateway health/scrape traffic contributes to its total.
  Existing Nginx access logs remain the source for gateway limit/rejection details.
- Express measures completed responses, not aborted connections, browser latency,
  frontend SSR or downstream queue latency. Notification acks are separate from
  email success (existing consumer can ack a recorded failed delivery).
- CPU and memory are Node process metrics, not total container/host metrics.
  Database/broker exporters, distributed tracing and alerting are not included.
- Metrics and monitoring are local-only and not ready for a public deployment.
  Prometheus retention is bounded by seven days or 512 MB of eligible TSDB blocks;
  WAL and other overhead can increase actual disk usage. Grafana/Prometheus use
  separate persistent volumes, leaving application data untouched.
- Metrics add some overhead; Phase 5 measurements predate this instrumentation.

## Interview explanation

Prometheus collects numerical time-series measurements; Grafana turns them
into dashboards. I instrumented each backend with counters and histograms,
added DNS discovery so horizontally scaled replicas are individually visible,
and used route templates to keep label cardinality bounded. The dashboard
distinguishes backend latency/error rate, process resources, cache effectiveness
and asynchronous consumer/email outcomes.
