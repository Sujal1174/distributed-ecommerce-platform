# Phase 5: Performance benchmarking

Status: Phase 5 complete for the defined local catalog benchmark scope; pilot, all 16 measured trials, configuration restoration, and final gateway regression verified.

## Approach

Run Grafana k6 locally as a temporary Docker container (`grafana/k6:1.5.0`). A dedicated benchmark-profile Nginx gateway is internal-only and accepts GET on the catalog-list endpoint. It uses Docker DNS, the same product instances, and the same round-robin and transport-retry configuration as the normal gateway, but has no edge rate limit or access logging and no additional 502 recovery route. The public gateway retains Phase 4 protection. Do not publish the benchmark gateway port or use it for production traffic.

The product listing's cache behavior is configurable using `CATALOG_CACHE_ENABLED` (default `true`). In bypass mode the same listing controller executes its PostgreSQL queries and skips its Redis cache lookup/write. Redis remains connected and other cache behavior is unchanged. No cache flush, database reset, or schema change is needed. `X-Catalog-Cache` records HIT, MISS or BYPASS. The benchmark is a read-only study of 4 fixed catalog pages, not a checkout, payment, or general e-commerce throughput test.

## Experiment design

| Variable | Settings |
|---|---|
| Product replicas | 1, 3 |
| Catalog cache | Warm Redis cache, bypass |
| Concurrent virtual users | 10, 30 |
| Measured duration | 15 seconds per cell |
| Repetitions | 2 (reverse configuration order on second round) |
| Request | GET catalog page 1–4, 12 products, name sort |

16 measured runs, with identical endpoint/query mix, shared database/Redis and host resources; explicit warm-up of all four pages before each run. Each virtual user issues requests continuously (closed workload). Compare achieved request/s and successful-response p50, p95, p99 latency at equal concurrency; report errors, 429, 5xx, transport errors and observed cache-hit fraction separately. The k6 counter rates use its reported test run time, including small setup/stop overhead; latency and counts are instrumented only during measured iterations. Successful responses must contain the expected catalog structure. The checkout path and authentication are outside this benchmark. No data is modified by k6.

Run with other local traffic minimized. The load generator, services and databases share a single Docker Desktop host; CPU, memory, network, database, Redis, gateway and load-generator bottlenecks can affect results. More replicas do not necessarily increase throughput on one host. Short runs and two repetitions are not a production capacity certification. Report actual values, including negative or inconclusive results, and distinguish successful throughput from attempted throughput.

## Stage 1: Pilot (PowerShell from repository root)

```powershell
docker compose build product-service
docker compose --profile benchmark pull k6
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase5-benchmark.ps1 -Pilot
```

The pilot tests three warm-cache replicas and one bypass replica at two VUs for five seconds each, verifies cache mode and successful responses, and restores three cached replicas. Only the product service image needs rebuilding. The script saves JSONs, CSV and host context under `benchmarks/results/<run-id>/`, and stops the internal benchmark gateway in a finally block. If interrupted forcibly, restore manually:

```powershell
$env:CATALOG_CACHE_ENABLED = 'true'
docker compose up -d --no-deps --no-build --pull never --scale product-service=3 product-service
docker compose --profile benchmark stop benchmark-gateway
Remove-Item Env:CATALOG_CACHE_ENABLED
```

### Verified pilot results (2026-12-26, local)

Docker Engine reported 16 available CPUs and 8,130,514,944 bytes of memory (~7.57 GiB); k6 image 1.5.0. Both pilot runs succeeded, their result files were saved at `benchmarks/results/20261226-005845-pilot-a7a60f/`, three warm replicas were restored, and the temporary gateway stopped.

| Condition | Requests successful | Successful req/s | p50 ms | p95 ms | p99 ms | Cache observed |
|---|---:|---:|---:|---:|---:|---|
| 3 replicas, warm cache | 3,737/3,737 | 688.20 | 2.02 | 3.88 | 5.76 | 100% HIT |
| 1 replica, bypass | 1,206/1,206 | 233.03 | 7.21 | 12.25 | 18.41 | 100% BYPASS |

Zero 429s, 5xx or transport errors occurred in either run. These five-second, two-VU pilots validate the harness; they deliberately change both replica count and cache mode, so neither factor's individual speedup can be inferred. Do not use the pilot as the main benchmark conclusion.

## Stage 2: Measured runs

Run only after pilot validation:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\phase5-benchmark.ps1
```

The script tests 16 cells sequentially and records actual results; expect around several minutes. It aborts for an invalid benchmark configuration (unexpected cache-mode response, 429, missing summary) rather than silently mislabeling the results. Overload errors are recorded rather than hidden. After restoration, rerun the gateway smoke, load distribution and functional regression suites. Benchmark conclusions must be derived from the actual saved summaries, not assumptions.

### Verified matrix results (2026-12-26, local)

Raw results, 16 JSON summaries, environment information and CSV are in `benchmarks/results/20261226-010126-matrix-43102e/`. All 16 trials completed; the script restored three healthy warm-cache replicas and stopped the temporary benchmark gateway. Across measured iterations, 327,744/327,744 valid responses succeeded, with zero 429s, 5xx, transport errors, or unexpected cache modes. All 270,546 warm-cache requests were hits and all 57,198 bypass requests bypassed the catalog cache as configured.

The table reports arithmetic means of the two trials' successful requests/s and per-run latency percentiles (not pooled request-level percentiles). All latencies are milliseconds, and all conditions had zero observed errors.

| VUs | Replicas | Cache | Successful req/s | p50 | p95 | p99 | Requests (2 trials) |
|---:|---:|---|---:|---:|---:|---:|---:|
| 10 | 1 | Bypass | 333.13 | 28.33 | 41.46 | 53.73 | 10,047 |
| 10 | 3 | Bypass | 579.53 | 14.66 | 29.56 | 37.65 | 17,794 |
| 10 | 1 | Warm | 1,469.26 | 5.80 | 10.49 | 15.25 | 44,204 |
| 10 | 3 | Warm | 2,233.17 | 3.32 | 7.81 | 12.62 | 68,211 |
| 30 | 1 | Bypass | 302.04 | 95.46 | 121.56 | 180.11 | 9,122 |
| 30 | 3 | Bypass | 669.32 | 35.53 | 92.50 | 111.15 | 20,235 |
| 30 | 1 | Warm | 1,742.99 | 15.91 | 23.86 | 33.30 | 52,410 |
| 30 | 3 | Warm | 3,517.07 | 7.49 | 13.73 | 19.89 | 105,721 |

Controlled comparisons at 30 VUs:

- **Scale, same warm cache:** 1,742.99 to 3,517.07 successful req/s (+101.8%, 2.02x), mean per-trial p95 23.86 to 13.73 ms (-42.5%).
- **Scale, same bypass mode:** 302.04 to 669.32 successful req/s (2.22x), mean per-trial p95 121.56 to 92.50 ms (-23.9%).
- **Cache, same three replicas:** 669.32 to 3,517.07 successful req/s (5.25x), mean per-trial p95 92.50 to 13.73 ms (-85.2%).
- **Cache, same one replica:** 302.04 to 1,742.99 successful req/s (5.77x), mean per-trial p95 121.56 to 23.86 ms (-80.4%).

At 10 VUs the corresponding scaling factors were 1.52x with warm cache and 1.74x with bypass. One-replica bypass throughput actually fell from 333.13 req/s at 10 VUs to 302.04 req/s at 30 VUs while p95 increased; this is consistent with contention/saturation but resource bottlenecks were not instrumented in this phase. Neither the two-repeat means nor the highest measured throughput is a general production capacity limit. Public gateway limits were not bypassed or disabled; results describe the temporary internal catalog benchmark gateway on one Docker host.

Suggested resume wording: “Benchmarked a three-replica Redis-cached catalog with k6 across 16 local trials (327k+ requests, 0 observed errors); improved mean throughput 2.02x and reduced mean p95 latency 42.5% versus one cached replica at 30 concurrent VUs.” Keep the local scope explicit when discussing results.

### Final regression results after restoration

- Gateway smoke: 17/17 passed, three healthy product replicas, benchmark gateway exited, 84 seeded/fixture products, eight seeded categories.
- Load distribution: 30/30 successful, 10 requests per replica, zero retries or recovery-path responses; no backend HTTP host ports published.
- Full functional regression: 41/41 passed, including authentication, catalog, price/stock safety, demo checkout, RabbitMQ/MailHog notification, ownership, admin authorization, shared-cache invalidation and role cleanup.

The regression retained synthetic accounts, one unpaid demo order and another out-of-stock test product; no existing data was deleted. The next phase is service observability and dashboards to help investigate resource bottlenecks and latency.
