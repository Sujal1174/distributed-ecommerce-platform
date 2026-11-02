import { logger } from "./logger";

type Item = { productId: string; quantity: number; priceCents: number };
type Result = { status: number; message: string };

async function callInventory(orderId: string, items?: Item[]): Promise<Result> {
  const url = process.env.INVENTORY_SERVICE_URL;
  const token = process.env.INVENTORY_INTERNAL_TOKEN;
  if (!url || !token) return { status: 503, message: "Inventory service is not configured" };
  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      const response = await fetch(`${url.replace(/\/$/, "")}/reservations/${orderId}${items ? "" : "/release"}`, {
        method: "POST",
        headers: { "Content-Type": "application/json", "X-Inventory-Token": token },
        body: JSON.stringify(items ? { items } : {}),
        signal: AbortSignal.timeout(4000),
      });
      const body = await response.json() as { state?: string; error?: string };
      if (response.ok && body.state === (items ? "reserved" : "released")) return { status: 200, message: "" };
      if ([400, 404, 409].includes(response.status)) return { status: response.status, message: body.error || "Inventory rejected request" };
      logger.warn(`Inventory operation returned unexpected HTTP ${response.status}`);
    } catch (error) { logger.warn("Inventory operation failed", error); }
  }
  return { status: 503, message: "Inventory service unavailable; retry later" };
}

export const reserveInventory = (orderId: string, items: Item[]) => callInventory(orderId, items);
export const releaseInventory = (orderId: string) => callInventory(orderId);
