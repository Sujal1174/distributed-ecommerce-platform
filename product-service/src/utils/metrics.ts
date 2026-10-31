import { createServer } from "http";
import { Registry, collectDefaultMetrics, Counter, Histogram } from "prom-client";
import { Request, Response, NextFunction } from "express";

const registry = new Registry();
collectDefaultMetrics({ register: registry });
type HttpLabel = "method" | "route" | "status_code";
const requests = new Counter<HttpLabel>({
  name: "http_requests_total",
  help: "Completed HTTP responses",
  labelNames: ["method", "route", "status_code"],
  registers: [registry],
});
const duration = new Histogram<HttpLabel>({
  name: "http_request_duration_seconds",
  help: "Duration of completed HTTP responses in seconds",
  labelNames: ["method", "route", "status_code"],
  buckets: [0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10],
  registers: [registry],
});
const methods = new Set(["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]);

export function httpMetrics(req: Request, res: Response, next: NextFunction) {
  const start = process.hrtime.bigint();
  res.once("finish", () => {
    const labels = {
      method: methods.has(req.method) ? req.method : "OTHER",
      // Express route templates, never raw URLs, IDs or query parameters.
      route: typeof req.route?.path === "string" ? req.route.path : "unmatched",
      status_code: String(res.statusCode),
    };
    requests.inc(labels);
    duration.observe(labels, Number(process.hrtime.bigint() - start) / 1e9);
  });
  next();
}

type CacheResult = "hit" | "miss" | "bypass";
const cacheRequests = new Counter<"result">({
  name: "catalog_cache_requests_total",
  help: "Completed catalog list requests by cache outcome",
  labelNames: ["result"],
  registers: [registry],
});
for (const result of ["hit", "miss", "bypass"] as const) cacheRequests.inc({ result }, 0);
export function recordCatalogCache(result: CacheResult) {
  cacheRequests.inc({ result });
}

/** Separate, internal listener; never mounted on the public API. */
export function startMetricsServer() {
  const port = Number(process.env.METRICS_PORT);
  if (!Number.isInteger(port) || port < 1 || port > 65535) return;
  const server = createServer(async (req, res) => {
    if (req.method !== "GET" || req.url !== "/metrics") {
      res.writeHead(404).end();
      return;
    }
    try {
      const body = await registry.metrics();
      res.writeHead(200, { "Content-Type": registry.contentType }).end(body);
    } catch {
      res.writeHead(500).end("Metrics collection failed");
    }
  });
  server.on("error", (error) => console.error("Metrics listener error:", error.message));
  server.listen(port, "0.0.0.0");
}
