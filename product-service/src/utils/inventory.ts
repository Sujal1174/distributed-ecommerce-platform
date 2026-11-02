import { Prisma, PrismaClient } from "@prisma/client";
import { clearCache } from "./cache";
import { logger } from "./logger";

const prisma = new PrismaClient();
export type InventoryItem = { productId: string; quantity: number; priceCents: number };
export class InventoryError extends Error {
  constructor(public status: number, message: string) { super(message); }
}
class Contention extends Error {}

async function retryTransaction<T>(operation: () => Promise<T>): Promise<T> {
  for (let attempt = 0; attempt < 5; attempt++) {
    try { return await operation(); }
    catch (error) {
      const retryable = error instanceof Contention ||
        error instanceof Prisma.PrismaClientKnownRequestError && ["P2002", "P2034"].includes(error.code);
      if (!retryable) throw error;
      if (attempt === 4) throw new InventoryError(409, "Inventory changed; retry checkout");
      await new Promise(resolve => setTimeout(resolve, 10 * (attempt + 1)));
    }
  }
  throw new InventoryError(409, "Inventory changed; retry checkout");
}

async function invalidate(ids: string[]) {
  // The DB transaction is already committed. Cache cannot roll it back.
  if (!ids.length) return;
  try {
    await Promise.all([clearCache("products:*"), ...ids.map(id => clearCache(`product:${id}`))]);
  } catch (error) { logger.warn("Inventory cache invalidation failed", error); }
}

export async function reserveInventory(orderId: string, requested: InventoryItem[]) {
  const items = [...requested].sort((a, b) => a.productId.localeCompare(b.productId));
  const fingerprint = JSON.stringify(items);
  await retryTransaction(() => prisma.$transaction(async tx => {
    const prior = await tx.inventoryReservation.findUnique({ where: { orderId } });
    if (prior) {
      if (prior.state !== "reserved" || prior.fingerprint !== fingerprint) {
        throw new InventoryError(409, "Reservation already released or different request");
      }
      return; // Same operation and payload: no second decrement.
    }
    await tx.inventoryReservation.create({ data: { orderId, fingerprint, state: "reserved" } });
    for (const item of items) {
      const product = await tx.product.findUnique({ where: { id: item.productId } });
      if (!product) throw new InventoryError(404, "Product not found");
      if (Math.round(product.price * 100) !== item.priceCents) {
        throw new InventoryError(409, "Product price changed; refresh cart");
      }
      if (product.stock < item.quantity) throw new InventoryError(409, "Insufficient stock");
      const result = await tx.product.updateMany({
        where: { id: product.id, version: product.version, stock: { gte: item.quantity } },
        data: { stock: { decrement: item.quantity }, version: { increment: 1 } },
      });
      if (result.count !== 1) throw new Contention();
      await tx.inventoryReservationItem.create({ data: { orderId, productId: product.id, quantity: item.quantity } });
    }
  }));
  await invalidate(items.map(item => item.productId));
}

export async function releaseInventory(orderId: string) {
  const ids = await retryTransaction(() => prisma.$transaction(async tx => {
    const reservation = await tx.inventoryReservation.findUnique({ where: { orderId }, include: { items: true } });
    if (!reservation) {
      // Tombstone prevents a delayed reserve request from allocating after compensation.
      await tx.inventoryReservation.create({ data: { orderId, fingerprint: "", state: "released" } });
      return [];
    }
    const items = [...reservation.items].sort((a, b) => a.productId.localeCompare(b.productId));
    if (reservation.state === "released") return items.map(item => item.productId);
    const result = await tx.inventoryReservation.updateMany({
      where: { orderId, state: "reserved" },
      data: { state: "released" },
    });
    if (result.count !== 1) throw new Contention();
    for (const item of items) {
      await tx.product.update({
        where: { id: item.productId },
        data: { stock: { increment: item.quantity }, version: { increment: 1 } },
      });
    }
    return items.map(item => item.productId);
  }));
  await invalidate(ids);
}
