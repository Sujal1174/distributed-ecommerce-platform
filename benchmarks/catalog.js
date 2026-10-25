import http from 'k6/http';
import { check, fail } from 'k6';
import { Counter, Trend } from 'k6/metrics';

const base = 'http://benchmark-gateway/api/catalog/products';
const mode = __ENV.CACHE_MODE || 'warm';
const vus = Number(__ENV.BENCH_VUS || 2);
const seconds = Number(__ENV.BENCH_SECONDS || 5);
const replicas = Number(__ENV.BENCH_REPLICAS || 3);
const label = __ENV.BENCH_LABEL || 'pilot';
const resultFile = __ENV.BENCH_RESULT_FILE || '/results/pilot.json';
if (!['warm', 'bypass'].includes(mode) || !Number.isInteger(vus) || vus < 1 || vus > 100 ||
    !Number.isInteger(seconds) || seconds < 3 || seconds > 120 || ![1, 3].includes(replicas)) {
  throw new Error('Invalid local benchmark configuration');
}

export const options = {
  scenarios: {
    catalog: { executor: 'constant-vus', vus, duration: `${seconds}s`, gracefulStop: '5s' },
  },
  summaryTrendStats: ['avg', 'med', 'p(95)', 'p(99)', 'max'],
};

const attempts = new Counter('catalog_attempts');
const successes = new Counter('catalog_successes');
const limited = new Counter('catalog_429');
const serverErrors = new Counter('catalog_5xx');
const transportErrors = new Counter('catalog_transport_errors');
const cacheHits = new Counter('catalog_cache_hits');
const cacheMisses = new Counter('catalog_cache_misses');
const cacheBypasses = new Counter('catalog_cache_bypasses');
const unexpectedCache = new Counter('catalog_unexpected_cache');
const latency = new Trend('catalog_success_latency', true);

function query(page) {
  return http.get(`${base}?page=${page}&limit=12&sort=name`, { timeout: '10s' });
}

function valid(r, page) {
  if (r.status !== 200) return false;
  try {
    const data = r.json();
    return data.products.length === 12 && data.pagination.page === page && data.pagination.total >= 80;
  } catch (_) { return false; }
}

export function setup() {
  // Prime the same four pages / DB query paths before every measured run.
  for (let pass = 0; pass < 2; pass++) {
    for (let page = 1; page <= 4; page++) {
      const r = query(page);
      if (!valid(r, page)) fail(`Warm-up catalog page ${page}: HTTP ${r.status}`);
      const cache = r.headers['X-Catalog-Cache'];
      if (mode === 'bypass' ? cache !== 'BYPASS' : pass === 1 && cache !== 'HIT') {
        fail(`Expected ${mode} at page ${page}; observed ${cache}`);
      }
    }
  }
}

export default function () {
  const page = ((__VU + __ITER) % 4) + 1;
  const r = query(page);
  const ok = valid(r, page);
  const cache = r.headers['X-Catalog-Cache'];
  check(r, { 'valid catalog HTTP 200': () => ok });
  attempts.add(1);
  successes.add(ok ? 1 : 0);
  limited.add(r.status === 429 ? 1 : 0);
  serverErrors.add(r.status >= 500 && r.status < 600 ? 1 : 0);
  transportErrors.add(r.status === 0 ? 1 : 0);
  cacheHits.add(ok && cache === 'HIT' ? 1 : 0);
  cacheMisses.add(ok && cache === 'MISS' ? 1 : 0);
  cacheBypasses.add(ok && cache === 'BYPASS' ? 1 : 0);
  unexpectedCache.add(ok && (mode === 'bypass' ? cache !== 'BYPASS' : !['HIT', 'MISS'].includes(cache)) ? 1 : 0);
  if (ok) latency.add(r.timings.duration);
}

export function handleSummary(data) {
  const values = (name) => data.metrics[name]?.values || {};
  const count = (name) => values(name).count || 0;
  const sent = count('catalog_attempts');
  const good = count('catalog_successes');
  const l = values('catalog_success_latency');
  const result = {
    label, replicas, cache_mode: mode, vus, duration_seconds: seconds,
    attempts: sent, successful: good, errors: sent - good,
    error_rate_pct: sent ? 100 * (sent - good) / sent : null,
    request_rps: values('catalog_attempts').rate || 0,
    successful_rps: values('catalog_successes').rate || 0,
    p50_ms: l.med ?? null, p95_ms: l['p(95)'] ?? null, p99_ms: l['p(99)'] ?? null,
    mean_ms: l.avg ?? null, http_429: count('catalog_429'), http_5xx: count('catalog_5xx'),
    transport_errors: count('catalog_transport_errors'),
    cache_hits: count('catalog_cache_hits'), cache_misses: count('catalog_cache_misses'),
    cache_bypasses: count('catalog_cache_bypasses'), unexpected_cache: count('catalog_unexpected_cache'),
    cache_hit_pct: good ? 100 * count('catalog_cache_hits') / good : null,
    test_run_duration_ms: data.state.testRunDurationMs,
  };
  return { stdout: `${JSON.stringify(result, null, 2)}\n`, [resultFile]: JSON.stringify(result, null, 2) + '\n' };
}
