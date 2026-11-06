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
import { checkoutMode, stripe, webhookSecret, createCheckoutSession, matchesOrder, canCancelExpired } from "../utils/stripeCheckout";

const prisma = new PrismaClient();
export const getCheckoutConfig = (_req: AuthRequest, res: Response) =>
  res.json({ mode: checkoutMode === "demo" ? "demo" : stripe ? "stripe" : "unavailable" });

// Only disclose the hosted URL after its identity is persisted locally.
async function checkoutUrl(order: Awaited<ReturnType<typeof loadOrder>>) {
  if (!stripe || !order || order.paymentMethod !== "stripe" || order.status !== "pending" || order.paidAt || !order.inventoryReserved) return null;
  if (!order.checkoutSessionId && Date.now() - order.createdAt.getTime() >= 29 * 60 * 1000) return null;
  const session = order.checkoutSessionId
    ? await stripe.checkout.sessions.retrieve(order.checkoutSessionId)
    : await createCheckoutSession(order);
  if (!matchesOrder(session, order) || session.status !== "open" || session.payment_status !== "unpaid" || !session.url) return null;
  const changed = await prisma.order.updateMany({
    where: { id: order.id, status: "pending", paidAt: null, OR: [{ checkoutSessionId: null }, { checkoutSessionId: session.id }] },
    data: { checkoutSessionId: session.id },
  });
  return changed.count === 1 ? session.url : null;
}

const loadOrder = (id: string) => prisma.order.findUnique({ where: { id }, include: { items: true } });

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

  // Both checkout modes allocate stock BEFORE creating an order. The product service
  // owns the transaction; a stable generated order ID makes its internal retries safe.
  const orderId = randomUUID();
  const allocate = true;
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
      paymentMethod,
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
      const url = await checkoutUrl(order);
      if (!url) return res.status(409).json({ error: "Checkout session unavailable; inspect the existing order", orderId: order.id });
      const updatedOrder = await loadOrder(order.id);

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
        checkoutUrl: url,
      });
    } catch {
      // Do not release stock on an ambiguous Stripe request outcome. The owner
      // can reopen the same order and retry with its stable idempotency key.
      logger.error(`Stripe checkout initialization failed; inspect order ${order.id}`);
      return res.status(502).json({ error: "Unable to initialize Stripe payment; retry from the existing order", orderId: order.id });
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

export const resumePayment = async (req: AuthRequest, res: Response) => {
  const order = await loadOrder(req.params.id);
  if (!order) return res.status(404).json({ error: "Order not found" });
  if (order.userId !== req.user!.id) return res.status(403).json({ error: "Access denied" });
  if (!stripe) return res.status(503).json({ error: "Stripe test checkout unavailable" });
  try {
    const url = await checkoutUrl(order);
    if (!url) return res.status(409).json({ error: "Order is not payable; reload its status" });
    return res.json({ checkoutUrl: url });
  } catch {
    logger.error(`Unable to resume Stripe checkout ${order.id}`);
    return res.status(502).json({ error: "Unable to resume payment; retry later" });
  }
};

// An expired, unpaid session is the only evidence used to cancel a Stripe
// order. This path is shared by the owner endpoint and the expiry webhook.
async function cancelExpired(order: NonNullable<Awaited<ReturnType<typeof loadOrder>>>, session: Stripe.Checkout.Session) {
  if (!canCancelExpired(session, order)) {
    return { status: 409, message: "Payment is not safely cancellable" };
  }
  await prisma.order.updateMany({
    where: { id: order.id, status: "pending", paidAt: null, OR: [{ checkoutSessionId: null }, { checkoutSessionId: session.id }] },
    data: { status: "cancelled", checkoutSessionId: session.id },
  });
  const current = await loadOrder(order.id);
  if (current?.status !== "cancelled" || current.paidAt || current.checkoutSessionId !== session.id) {
    return { status: 409, message: "Order state changed; reload before retrying" };
  }
  const released = await releaseInventory(order.id);
  return released.status === 200 ? { status: 200, message: "" } : { status: 503, message: "Order cancelled; inventory release pending, retry cancellation" };
}

export const cancelPayment = async (req: AuthRequest, res: Response) => {
  const order = await loadOrder(req.params.id);
  if (!order) return res.status(404).json({ error: "Order not found" });
  if (order.userId !== req.user!.id) return res.status(403).json({ error: "Access denied" });
  if (order.paymentMethod !== "stripe" || order.paidAt || !["pending", "cancelled"].includes(order.status)) {
    return res.status(409).json({ error: "Only unpaid Stripe orders can be cancelled" });
  }
  if (!stripe) return res.status(503).json({ error: "Stripe test checkout unavailable" });
  if (!order.checkoutSessionId) return res.status(409).json({ error: "Session identity unavailable; try resuming payment or contact support" });
  try {
    let session = await stripe.checkout.sessions.retrieve(order.checkoutSessionId);
    if (!matchesOrder(session, order)) return res.status(409).json({ error: "Checkout session does not match order" });
    if (session.status === "open" && session.payment_status === "unpaid") {
      try { session = await stripe.checkout.sessions.expire(session.id); }
      catch { session = await stripe.checkout.sessions.retrieve(session.id); }
    }
    const result = await cancelExpired(order, session);
    if (result.status !== 200) return res.status(result.status).json({ error: result.message });
    return res.json(await loadOrder(order.id));
  } catch {
    logger.error(`Unable to cancel Stripe checkout ${order.id}`);
    return res.status(502).json({ error: "Unable to verify cancellation; retry later" });
  }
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

  if (status === "cancelled" && (order.paymentMethod === "stripe" || order.paymentIntentId)) {
    return res.status(409).json({ error: "Stripe orders require payment-aware cancellation; paid orders cannot be cancelled here" });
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
  if (status === "confirmed" && (order.paymentMethod === "stripe" || order.paymentIntentId) && !order.paidAt) {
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
      webhookSecret
    );
  } catch {
    return res.status(400).json({ error: "Invalid signature" });
  }

  if (event.livemode) return res.status(400).json({ error: "Live events are not supported" });
  if (event.type !== "checkout.session.completed" && event.type !== "checkout.session.expired") return res.json({ received: true });
  const snapshot = event.data.object as Stripe.Checkout.Session;
  const orderId = snapshot.metadata?.orderId;
  if (!orderId) return res.json({ received: true });
  const order = await loadOrder(orderId);
  if (!order) return res.json({ received: true });
  const session = await stripe.checkout.sessions.retrieve(snapshot.id);
  if (!matchesOrder(session, order)) return res.status(400).json({ error: "Checkout session does not match order" });
  if (event.type === "checkout.session.completed" && session.status === "complete" && session.payment_status === "paid" && typeof session.payment_intent === "string") {
    // Compare-and-set: only the first valid event confirms the pending order.
    const changed = await prisma.order.updateMany({
      where: { id: orderId, status: "pending", paidAt: null, OR: [{ checkoutSessionId: null }, { checkoutSessionId: session.id }] },
      data: { status: "confirmed", paidAt: new Date(), checkoutSessionId: session.id, paymentIntentId: session.payment_intent },
    });
    if (changed.count === 1) {
      // Best-effort notification; no transactional outbox in this local project.
      try { await publishEvent("payment.confirmed", { orderId, userId: order.userId, customerEmail: order.customerEmail }); }
      catch { logger.error(`Payment confirmed but notification publish failed: ${orderId}`); }
      logger.info(`Test payment confirmed for order ${orderId}`);
    }
  } else if (event.type === "checkout.session.expired" && session.status === "expired" && session.payment_status === "unpaid") {
    const result = await cancelExpired(order, session);
    if (result.status !== 200) return res.status(result.status).json({ error: result.message });
  }
  return res.json({ received: true });
};
