import { Response } from "express";
import { PrismaClient } from "@prisma/client";
import Stripe from "stripe";
import { validationResult } from "express-validator";
import { AuthRequest, CreateOrderBody, ORDER_STATUS_FLOW } from "../types";
import { publishEvent } from "../utils/rabbitmq";
import { generateInvoice } from "../utils/invoice";
import { logger } from "../utils/logger";
import { randomUUID } from "crypto";
import { reserveInventory, releaseInventory } from "../utils/inventory";

const prisma = new PrismaClient();
const stripeKey = process.env.STRIPE_SECRET_KEY || "";
const stripe = stripeKey.startsWith("sk_live") || stripeKey.startsWith("sk_test_") && !stripeKey.includes("placeholder")
  ? new Stripe(stripeKey)
  : null;
const checkoutMode = process.env.CHECKOUT_MODE || "stripe";

export const getCheckoutConfig = (_req: AuthRequest, res: Response) =>
  res.json({ mode: checkoutMode === "demo" ? "demo" : "stripe" });

export const createOrder = async (req: AuthRequest, res: Response) => {
  const errors = validationResult(req);
  if (!errors.isEmpty()) return res.status(400).json({ errors: errors.array() });
  const { items: requestedItems, shippingAddress, paymentMethod } = req.body as CreateOrderBody;
  if (paymentMethod !== checkoutMode || !["demo", "stripe"].includes(paymentMethod)) {
    return res.status(400).json({ error: "Payment method unavailable" });
  }
  if (paymentMethod === "stripe" && !stripe) {
    return res.status(503).json({ error: "Stripe is not configured" });
  }

  if (new Set(requestedItems.map((item) => item.productId)).size !== requestedItems.length) {
    return res.status(400).json({ error: "Duplicate product IDs are not allowed" });
  }

  // Product service owns prices and stock. Never trust the cart's values alone.
  const productBase = (process.env.PRODUCT_SERVICE_URL || "http://localhost:3002").replace(/\/$/, "");
  type CheckoutProduct = { id: string; name: string; price: number; stock: number; images: string[] };
  let catalog: (CheckoutProduct | null)[];
  try {
    catalog = await Promise.all(requestedItems.map(async ({ productId }) => {
      const response = await fetch(`${productBase}/products/${encodeURIComponent(productId)}/checkout`, {
        signal: AbortSignal.timeout(5000),
      });
      if (response.status === 404) return null;
      if (!response.ok) throw new Error(`Catalog lookup returned ${response.status}`);
      const product = await response.json() as CheckoutProduct;
      if (product.id !== productId || typeof product.name !== "string" ||
          !Number.isFinite(product.price) || product.price < 0 || !Number.isSafeInteger(product.stock) ||
          !Array.isArray(product.images)) throw new Error("Invalid checkout product data");
      return product;
    }));
  } catch (error) {
    logger.error("Unable to validate order against product service", error);
    return res.status(503).json({ error: "Product service unavailable; retry later" });
  }
  const items: CreateOrderBody["items"] = [];
  for (let i = 0; i < requestedItems.length; i++) {
    const requested = requestedItems[i];
    const product = catalog[i];
    if (!product) return res.status(404).json({ error: "Product not found" });
    if (requested.quantity > product.stock) return res.status(409).json({ error: "Insufficient stock" });
    if (Math.round(requested.price * 100) !== Math.round(product.price * 100)) {
      return res.status(409).json({ error: "Product price changed; refresh cart" });
    }
    items.push({ productId: product.id, name: product.name, price: product.price,
      quantity: requested.quantity, image: product.images[0] });
  }

  const subtotalCents = items.reduce((sum, item) => sum + Math.round(item.price * 100) * item.quantity, 0);
  if (!Number.isSafeInteger(subtotalCents)) return res.status(400).json({ error: "Order total exceeds supported amount" });
  const subtotal = subtotalCents / 100;
  const shipping = subtotal > 100 ? 0 : 10;
  const total = (subtotalCents + shipping * 100) / 100;

  // Demo checkout allocates stock BEFORE creating an order. The product service
  // owns the transaction; a stable generated order ID makes its internal retries safe.
  const orderId = randomUUID();
  const allocate = paymentMethod === "demo";
  if (allocate) {
    const allocation = await reserveInventory(orderId, items.map(item => ({
      productId: item.productId, quantity: item.quantity, priceCents: Math.round(item.price * 100),
    })));
    if (allocation.status !== 200) {
      const released = await releaseInventory(orderId);
      if (released.status !== 200) logger.error(`Inventory compensation requires reconciliation: ${orderId}`);
      return res.status(allocation.status).json({ error: allocation.message });
    }
  }
  const create = () => prisma.order.create({
    data: {
      id: orderId,
      inventoryReserved: allocate,
      userId: req.user!.id,
      customerEmail: req.user!.email,
      subtotal,
      shipping,
      total,
      shippingAddress,
      items: {
        create: items.map((item) => ({
          productId: item.productId,
          name: item.name,
          price: item.price,
          quantity: item.quantity,
          image: item.image,
        })),
      },
    },
    include: { items: true },
  });
  let order;
  try { order = await create(); }
  catch (error) {
    // The write may have committed before a connection error. Only compensate
    // when a fresh read confirms that no order exists; otherwise retain inventory.
    let existing;
    try { existing = await prisma.order.findUnique({ where: { id: orderId }, include: { items: true } }); }
    catch (lookupError) {
      logger.error(`Order creation outcome unknown; reconcile ${orderId}`, lookupError);
      throw error;
    }
    if (existing) order = existing;
    else {
      if (allocate) {
        const released = await releaseInventory(orderId);
        if (released.status !== 200) logger.error(`Inventory compensation requires reconciliation: ${orderId}`);
      }
      throw error;
    }
  }

  if (paymentMethod === "stripe" && stripe) {
    try {
      const paymentIntent = await stripe.paymentIntents.create({
        amount: Math.round(total * 100),
        currency: "usd",
        metadata: { orderId: order.id },
      });

      const updatedOrder = await prisma.order.update({
        where: { id: order.id },
        data: { paymentIntentId: paymentIntent.id },
        include: { items: true },
      });

      await publishEvent("order.created", {
        orderId: order.id,
        userId: req.user!.id,
        customerEmail: req.user!.email,
        total,
        items,
      });

      logger.info(`Order created with Stripe: ${order.id}`);
      return res.status(201).json({
        order: updatedOrder,
        clientSecret: paymentIntent.client_secret,
      });
    } catch (stripeError) {
      logger.error("Stripe payment initialization failed:", stripeError);
      return res.status(502).json({ error: "Unable to initialize Stripe payment", orderId: order.id });
    }
  }

  await publishEvent("order.created", {
    orderId: order.id,
    userId: req.user!.id,
    customerEmail: req.user!.email,
    total,
    items,
  });

  logger.info(`Order created: ${order.id}`);
  return res.status(201).json({ order, paymentMode: "demo" });
};

export const getOrders = async (req: AuthRequest, res: Response) => {
  const page = parseInt(req.query.page as string) || 1;
  const limit = parseInt(req.query.limit as string) || 10;
  const skip = (page - 1) * limit;

  const where: any = {};

  if (req.user!.role !== "ADMIN") {
    where.userId = req.user!.id;
  }

  const [orders, total] = await Promise.all([
    prisma.order.findMany({
      where,
      include: { items: true },
      skip,
      take: limit,
      orderBy: { createdAt: "desc" },
    }),
    prisma.order.count({ where }),
  ]);

  return res.json({
    orders,
    pagination: {
      page,
      limit,
      total,
      totalPages: Math.ceil(total / limit),
    },
  });
};

export const getOrderById = async (req: AuthRequest, res: Response) => {
  const { id } = req.params;

  const order = await prisma.order.findUnique({
    where: { id },
    include: { items: true },
  });

  if (!order) {
    return res.status(404).json({ error: "Order not found" });
  }

  if (req.user!.role !== "ADMIN" && order.userId !== req.user!.id) {
    return res.status(403).json({ error: "Access denied" });
  }

  return res.json(order);
};

export const updateOrderStatus = async (req: AuthRequest, res: Response) => {
  const { id } = req.params;
  const { status } = req.body;

  const order = await prisma.order.findUnique({ where: { id } });
  if (!order) {
    return res.status(404).json({ error: "Order not found" });
  }

  // Cancellation is retryable after a cross-service release failure.
  if (status === "cancelled" && order.status === "cancelled" && order.inventoryReserved) {
    const result = await releaseInventory(id);
    if (result.status !== 200) return res.status(503).json({ error: "Order cancelled; inventory release pending, retry cancellation" });
    const current = await prisma.order.findUnique({ where: { id }, include: { items: true } });
    return res.json(current);
  }

  const allowedTransitions = ORDER_STATUS_FLOW[order.status] || [];
  if (!allowedTransitions.includes(status)) {
    return res.status(400).json({
      error: `Cannot transition from ${order.status} to ${status}`,
      allowedTransitions: allowedTransitions,
    });
  }

  const updateData: any = { status };

  // Fulfillment status is not proof of payment; only the payment webhook sets paidAt.
  if (status === "confirmed" && (checkoutMode !== "demo" || order.paymentIntentId) && !order.paidAt) {
    return res.status(409).json({ error: "Payment has not been confirmed" });
  }

  if (status === "shipped") {
    updateData.trackingNumber =
      "BR" + Math.random().toString(36).substring(2, 10).toUpperCase();
    updateData.estimatedDelivery = new Date(
      Date.now() + 7 * 24 * 60 * 60 * 1000
    );
  }

  const changed = await prisma.order.updateMany({
    where: { id, status: order.status },
    data: updateData,
  });
  if (changed.count !== 1) return res.status(409).json({ error: "Order status changed; reload before retrying" });
  const updated = await prisma.order.findUniqueOrThrow({ where: { id }, include: { items: true } });
  if (status === "cancelled" && order.inventoryReserved) {
    const result = await releaseInventory(id);
    if (result.status !== 200) return res.status(503).json({ error: "Order cancelled; inventory release pending, retry cancellation" });
  }

  const eventMap: Record<string, string> = {
    confirmed: "order.confirmed",
    shipped: "order.shipped",
    delivered: "order.delivered",
    cancelled: "order.cancelled",
  };

  if (eventMap[status]) {
    await publishEvent(eventMap[status], {
      orderId: id,
      userId: order.userId,
      customerEmail: order.customerEmail,
      status,
      trackingNumber: updated.trackingNumber,
      estimatedDelivery: updated.estimatedDelivery,
    });
  }

  logger.info(`Order ${id} status updated to ${status}`);
  return res.json(updated);
};

export const getOrderTracking = async (req: AuthRequest, res: Response) => {
  const { id } = req.params;

  const order = await prisma.order.findUnique({
    where: { id },
    select: {
      id: true,
      userId: true,
      status: true,
      trackingNumber: true,
      estimatedDelivery: true,
      createdAt: true,
      updatedAt: true,
    },
  });

  if (!order) {
    return res.status(404).json({ error: "Order not found" });
  }

  if (req.user!.role !== "ADMIN" && order.userId !== req.user!.id) {
    return res.status(403).json({ error: "Access denied" });
  }

  const { userId, ...tracking } = order;
  return res.json(tracking);
};

export const downloadInvoice = async (req: AuthRequest, res: Response) => {
  const { id } = req.params;

  const order = await prisma.order.findUnique({
    where: { id },
    include: { items: true },
  });

  if (!order) {
    return res.status(404).json({ error: "Order not found" });
  }

  if (req.user!.role !== "ADMIN" && order.userId !== req.user!.id) {
    return res.status(403).json({ error: "Access denied" });
  }

  const pdf = await generateInvoice({
    orderId: order.id,
    customerName: req.user!.email,
    customerEmail: req.user!.email,
    items: order.items,
    subtotal: order.subtotal,
    shipping: order.shipping,
    discount: order.discount,
    total: order.total,
    createdAt: order.createdAt,
  });

  res.setHeader("Content-Type", "application/pdf");
  res.setHeader(
    "Content-Disposition",
    `attachment; filename=invoice-${order.id}.pdf`
  );
  res.send(pdf);
};

export const stripeWebhook = async (req: AuthRequest, res: Response) => {
  if (!stripe || checkoutMode !== "stripe") {
    return res.status(400).json({ error: "Stripe not configured" });
  }

  const sig = req.headers["stripe-signature"] as string;

  let event: Stripe.Event;
  try {
    event = stripe.webhooks.constructEvent(
      req.body,
      sig,
      process.env.STRIPE_WEBHOOK_SECRET || ""
    );
  } catch {
    return res.status(400).json({ error: "Invalid signature" });
  }

  if (event.type === "payment_intent.succeeded") {
    const paymentIntent = event.data.object as Stripe.PaymentIntent;
    const orderId = paymentIntent.metadata.orderId;

    if (orderId) {
      const order = await prisma.order.update({
        where: { id: orderId },
        data: { status: "confirmed", paidAt: new Date() },
      });

      await publishEvent("payment.confirmed", { orderId, userId: order.userId, customerEmail: order.customerEmail });
      logger.info(`Payment confirmed for order ${orderId}`);
    }
  }

  return res.json({ received: true });
};
