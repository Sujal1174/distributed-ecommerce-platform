import { createServer } from "http";
import { Registry, collectDefaultMetrics, Counter } from "prom-client";

const registry = new Registry();
collectDefaultMetrics({ register: registry });
const eventNames = ["order.created", "payment.confirmed", "order.shipped", "order.delivered", "other"];
const eventCounter = new Counter<"event" | "outcome">({
  name: "notification_events_total",
  help: "RabbitMQ messages acknowledged or rejected",
  labelNames: ["event", "outcome"],
  registers: [registry],
});
const emailCounter = new Counter<"event" | "result">({
  name: "notification_email_deliveries_total",
  help: "Final email transport outcomes after existing retries",
  labelNames: ["event", "result"],
  registers: [registry],
});
for (const event of eventNames) {
  for (const outcome of ["ack", "nack"]) eventCounter.inc({ event, outcome }, 0);
  for (const result of ["sent", "failed", "invalid_recipient"]) emailCounter.inc({ event, result }, 0);
}
function eventLabel(event: string) {
  return eventNames.includes(event) ? event : "other";
}
export function recordNotificationEvent(event: string, outcome: "ack" | "nack") {
  eventCounter.inc({ event: eventLabel(event), outcome });
}
export function recordEmailDelivery(event: string, result: "sent" | "failed" | "invalid_recipient") {
  emailCounter.inc({ event: eventLabel(event), result });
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
