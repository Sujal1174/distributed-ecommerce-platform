// Executed via stdin inside order-service, never exposes the internal token.
const { resolve4 } = require("node:dns/promises");
const { randomUUID } = require("node:crypto");
const assert = require("node:assert/strict");

async function main() {
  const [low, high] = process.argv.slice(2);
  const ips = [...new Set(await resolve4("product-service"))].sort();
  assert.equal(ips.length, 3, "Expected three replicas");
  const token = process.env.INVENTORY_INTERNAL_TOKEN;
  assert.ok(token, "Missing internal token");
  const read = async (id) => {
    const response = await fetch(`http://${ips[0]}:3002/products/${id}/checkout`, { signal: AbortSignal.timeout(5000) });
    assert.equal(response.status, 200);
    return response.json();
  };
  const post = async (index, id, items, authorized = true) => {
    const response = await fetch(`http://${ips[index % ips.length]}:9465/reservations/${id}${items ? "" : "/release"}`, {
      method: "POST", headers: { "Content-Type": "application/json", "X-Inventory-Token": authorized ? token : "invalid" },
      body: JSON.stringify(items ? { items } : {}), signal: AbortSignal.timeout(8000),
    });
    await response.text();
    return response.status;
  };
  const a = await read(low), b = await read(high);
  assert.equal(a.stock, 2); assert.equal(b.stock, 0);
  const line = { productId: low, quantity: 1, priceCents: Math.round(a.price * 100) };
  const unavailable = { productId: high, quantity: 1, priceCents: Math.round(b.price * 100) };
  const same = async (stock, version) => {
    const now = await read(low);
    assert.equal(now.stock, stock); assert.equal(now.version, version);
  };
  const rolledBack = randomUUID(), replay = randomUUID(), tombstone = randomUUID();
  try {
    assert.equal(await post(0, replay, [line], false), 403);
    assert.equal(await post(0, rolledBack, [line, unavailable]), 409);
    await same(2, a.version);
    assert.equal((await read(high)).version, b.version);
    console.log("Multi-item transaction rolled back stock and version; internal access denied without token");

    assert.equal(await post(0, replay, [{ ...line, priceCents: line.priceCents + 1 }]), 409);
    await same(2, a.version);
    assert.equal(await post(0, replay, [line]), 200);
    assert.equal(await post(1, replay, [line]), 200);
    await same(1, a.version + 1);
    assert.equal(await post(2, replay, [{ ...line, quantity: 2 }]), 409);
    await same(1, a.version + 1);
    assert.equal(await post(1, replay, null), 200);
    assert.equal(await post(2, replay, null), 200);
    await same(2, a.version + 2);
    assert.equal(await post(0, replay, [line]), 409);
    assert.equal(await post(2, tombstone, null), 200);
    assert.equal(await post(1, tombstone, [line]), 409);
    await same(2, a.version + 2);
    console.log("Three replicas: stale price rejected, duplicate reserve/release applied once, altered payload and late reserve rejected");
  } finally {
    // Idempotent compensation; fixture rows remain for audit.
    await post(0, replay, null);
    await post(0, rolledBack, null);
  }
}
main().catch(error => { console.error(error.message); process.exitCode = 1; });
