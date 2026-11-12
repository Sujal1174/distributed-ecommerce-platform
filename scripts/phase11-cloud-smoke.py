"""EC2-only smoke test; writes one synthetic unpaid order, no live payment/email."""
import collections
import json
import secrets
import subprocess
import time
import urllib.error
import urllib.request

DC = ["sudo", "docker", "compose", "--env-file", ".env.cloud.local",
      "-p", "ecommerce-cloud", "-f", "docker-compose.yml", "-f", "docker-compose.cloud.yml"]
GATEWAY = "http://127.0.0.1:8080"


def require(condition, message):
    if not condition:
        raise RuntimeError(message)
    print("PASS:", message, flush=True)


def request(url, method="GET", body=None, token=None, expected=200, parse=True):
    headers = {}
    if token:
        headers["Authorization"] = "Bearer " + token
    payload = None
    if body is not None:
        payload = json.dumps(body).encode()
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=payload, headers=headers, method=method)
    try:
        response = urllib.request.urlopen(req, timeout=15)
    except urllib.error.HTTPError as error:
        response = error
    with response:
        if response.status != expected:
            raise RuntimeError(f"{method} {url}: expected {expected}, got {response.status}")
        content = response.read()
        return (json.loads(content) if parse else content), response.headers


def api(path, **kwargs):
    return request(GATEWAY + path, **kwargs)


def run():
    # Verify transport in the actual remote container before creating an order.
    subprocess.run(DC + ["exec", "-T", "notification-service", "node", "-e",
        "process.exit(process.env.EMAIL_TRANSPORT === 'smtp' && "
        "process.env.SMTP_HOST === 'mailhog' && process.env.SMTP_PORT === '1025' ? 0 : 1)"],
        check=True)
    config, _ = api("/api/order/checkout/config")
    require(config.get("mode") == "demo", "Demo mode and MailHog-only transport verified")
    request("http://127.0.0.1:3000", parse=False)
    require(True, "Cloud storefront HTTP 200")
    health, _ = api("/health")
    require(health.get("status") == "ok", "Cloud Nginx gateway healthy")
    catalog, _ = api("/api/catalog/products?limit=12")
    categories, _ = api("/api/catalog/categories")
    require(catalog["pagination"]["total"] >= 80 and len(categories) == 8,
            "Seeded catalog and eight categories available")
    distribution = collections.Counter()
    for _ in range(30):
        result, headers = api("/api/catalog/products?page=1&limit=3")
        require_header = headers.get("X-Upstream-Addr", "")
        if not require_header or "," in require_header or headers.get("X-Catalog-Recovery") or len(result["products"]) != 3:
            raise RuntimeError("Invalid catalog response or unexpected upstream retry")
        distribution[require_header] += 1
    require(len(distribution) == 3, f"30/30 catalog requests across three upstreams: {dict(distribution)}")
    targets, _ = request("http://127.0.0.1:9090/api/v1/targets")
    active = targets["data"]["activeTargets"]
    product_targets = [t for t in active if t["labels"].get("job") == "product"]
    require(len(active) == 7 and all(t["health"] == "up" for t in active)
            and len(product_targets) == 3, "Seven healthy Prometheus targets including three product replicas")
    grafana, _ = request("http://127.0.0.1:3001/api/health")
    require(grafana.get("database") == "ok", "Grafana database healthy")
    request("http://127.0.0.1:8025/api/v2/messages?limit=1")
    candidate = next((p for p in catalog["products"] if p["stock"] > 0), None)
    require(candidate is not None, "Stocked test product available")
    path = f"/api/catalog/products/{candidate['id']}/checkout"
    before, _ = api(path)
    email = f"cloud-smoke-{secrets.token_hex(12)}@example.com"
    user, _ = api("/api/auth/register", method="POST", expected=201,
                  body={"name": "Cloud Smoke Test", "email": email,
                        "password": "Test-" + secrets.token_hex(18) + "!"})
    token = user["accessToken"]
    require(user["user"]["email"] == email, "Synthetic account registered")
    response, _ = api("/api/order/orders", method="POST", token=token, expected=201,
                      body={"items": [{"productId": before["id"], "name": before["name"],
                                       "price": before["price"], "quantity": 1}],
                            "shippingAddress": {"street": "1 Test Street", "city": "Test City",
                                                "state": "Test State", "zip": "000000", "country": "Test"},
                            "paymentMethod": "demo"})
    order = response["order"]
    order_id = order["id"]
    print("Synthetic order:", order_id, flush=True)
    require(response["paymentMode"] == "demo" and order["status"] == "pending"
            and not order.get("paidAt") and not order.get("paymentIntentId")
            and order.get("inventoryReserved") is True, "Unpaid demo order persisted with allocation")
    after, _ = api(path)
    require(after["stock"] == before["stock"] - 1 and after["version"] == before["version"] + 1,
            "Stock decremented and version incremented exactly once")
    detail, _ = api(f"/api/order/orders/{order_id}", token=token)
    require(detail["id"] == order_id and detail["userId"] == user["user"]["id"], "Owner order lookup")
    print("Waiting up to 90 seconds for local MailHog notification...", flush=True)
    deadline = time.monotonic() + 90
    while time.monotonic() < deadline:
        mail, _ = request("http://127.0.0.1:8025/api/v2/messages?limit=100")
        if any(order_id in " ".join(item["Content"]["Headers"].get("Subject", []))
               and email in " ".join(item["Content"]["Headers"].get("To", []))
               for item in mail["items"]):
            require(True, "RabbitMQ order notification reached correct synthetic recipient")
            return
        time.sleep(2)
    raise RuntimeError("Matching notification not found; order retained for inspection")


if __name__ == "__main__":
    run()
