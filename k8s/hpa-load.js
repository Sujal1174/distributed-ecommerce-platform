import http from "k6/http";
import { check } from "k6";

// Bounded internal catalog traffic specifically for CPU autoscaling.
// Do not change the public gateway rate limits for this experiment.
export const options = {
  scenarios: {
    catalog: {
      executor: "constant-arrival-rate",
      rate: 1200,
      timeUnit: "1s",
      duration: "120s",
      preAllocatedVUs: 20,
      maxVUs: 50,
      gracefulStop: "5s",
    },
  },
  discardResponseBodies: true,
  noConnectionReuse: true,
  thresholds: { http_req_failed: ["rate<0.01"], checks: ["rate>0.99"] },
};

export default function () {
  const response = http.get("http://product-service:3002/products?page=1&limit=12", {
    timeout: "5s",
    tags: { workload: "hpa-catalog" },
  });
  check(response, { "catalog HTTP 200": (r) => r.status === 200 });
}
