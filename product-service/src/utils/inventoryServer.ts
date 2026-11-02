import express, { Request, Response } from "express";
import { timingSafeEqual } from "crypto";
import { reserveInventory, releaseInventory, InventoryError, InventoryItem } from "./inventory";
import { httpMetrics } from "./metrics";
import { logger } from "./logger";
import { asyncHandler } from "../middlewares/requestValidation";
import { errorHandler } from "../middlewares/errorHandler";

const validId = (value: unknown): value is string =>
  typeof value === "string" && /^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i.test(value);

export function startInventoryServer() {
  const token = process.env.INVENTORY_INTERNAL_TOKEN;
  const port = Number(process.env.INVENTORY_PORT);
  if (!token || !Number.isInteger(port) || port < 1 || port > 65535) return;
  const app = express();
  app.use(httpMetrics);
  app.use((req, res, next) => {
    const supplied = Buffer.from(req.get("x-inventory-token") || "");
    const expected = Buffer.from(token);
    if (supplied.length !== expected.length || !timingSafeEqual(supplied, expected)) {
      res.status(403).json({ error: "Internal access required" });
      return;
    }
    next();
  });
  app.use(express.json({ limit: "100kb" }));
  app.post("/reservations/:orderId", asyncHandler(async (req: Request, res: Response) => {
    const { orderId } = req.params;
    const raw = req.body?.items;
    if (!validId(orderId) || !Array.isArray(raw) || raw.length < 1 || raw.length > 20 ||
      !raw.every(item => item && validId(item.productId) && Number.isSafeInteger(item.quantity) &&
        item.quantity >= 1 && item.quantity <= 10000 && Number.isSafeInteger(item.priceCents) && item.priceCents >= 0) ||
      new Set(raw.map(item => item.productId)).size !== raw.length) {
      return res.status(400).json({ error: "Invalid reservation" });
    }
    const items: InventoryItem[] = raw.map(({ productId, quantity, priceCents }) => ({ productId, quantity, priceCents }));
    try { await reserveInventory(orderId, items); return res.json({ state: "reserved" }); }
    catch (error) {
      if (error instanceof InventoryError) return res.status(error.status).json({ error: error.message });
      throw error;
    }
  }));
  app.post("/reservations/:orderId/release", asyncHandler(async (req, res) => {
    if (!validId(req.params.orderId)) return res.status(400).json({ error: "Invalid order ID" });
    try { await releaseInventory(req.params.orderId); return res.json({ state: "released" }); }
    catch (error) {
      if (error instanceof InventoryError) return res.status(error.status).json({ error: error.message });
      throw error;
    }
  }));
  app.use(errorHandler);
  app.listen(port, "0.0.0.0", () => logger.info("Internal inventory listener started"));
}
