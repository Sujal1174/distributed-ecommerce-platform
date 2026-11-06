import Stripe from "stripe";
import { Order, OrderItem } from "@prisma/client";

const key = process.env.STRIPE_SECRET_KEY || "";
export const webhookSecret = process.env.STRIPE_WEBHOOK_SECRET || "";
export const checkoutMode = process.env.CHECKOUT_MODE || "demo";
const returnBase = (process.env.CHECKOUT_RETURN_URL || process.env.FRONTEND_URL || "http://localhost:3000").replace(/\/+$/, "");

// Portfolio deployment deliberately never accepts live-mode credentials.
export const stripe = checkoutMode === "stripe" && /^sk_test_[A-Za-z0-9]+$/.test(key) &&
  !key.includes("placeholder") && /^whsec_[A-Za-z0-9]+$/.test(webhookSecret) &&
  !webhookSecret.includes("placeholder")
  ? new Stripe(key, { maxNetworkRetries: 1, timeout: 10000 }) : null;

export async function createCheckoutSession(order: Order & { items: OrderItem[] }) {
  if (!stripe) throw new Error("Stripe test checkout unavailable");
  // Stable parameters and idempotency key allow a retry of this same order.
  const lineItems: Stripe.Checkout.SessionCreateParams.LineItem[] = order.items.map(item => ({
    price_data: { currency: "usd", unit_amount: Math.round(item.price * 100), product_data: { name: item.name } },
    quantity: item.quantity,
  }));
  if (order.shipping > 0) lineItems.push({
    price_data: { currency: "usd", unit_amount: Math.round(order.shipping * 100), product_data: { name: "Shipping" } },
    quantity: 1,
  });
  return stripe.checkout.sessions.create({
    mode: "payment",
    payment_method_types: ["card"],
    line_items: lineItems,
    client_reference_id: order.id,
    metadata: { orderId: order.id },
    payment_intent_data: { metadata: { orderId: order.id } },
    // Fixed relative to order creation so a retry has identical parameters.
    expires_at: Math.floor(order.createdAt.getTime() / 1000) + 3600,
    success_url: `${returnBase}/account/orders/${order.id}?payment=returned`,
    cancel_url: `${returnBase}/account/orders/${order.id}?payment=cancelled`,
  }, { idempotencyKey: `checkout-${order.id}` });
}

export function matchesOrder(session: Stripe.Checkout.Session, order: Order): boolean {
  return session.livemode === false && session.mode === "payment" &&
    session.id.startsWith("cs_test_") && session.metadata?.orderId === order.id &&
    session.client_reference_id === order.id && session.currency === "usd" &&
    session.amount_total === Math.round(order.total * 100) &&
    order.paymentMethod === "stripe" && order.inventoryReserved &&
    (order.checkoutSessionId === null || order.checkoutSessionId === session.id);
}

export function canCancelExpired(session: Stripe.Checkout.Session, order: Order): boolean {
  return matchesOrder(session, order) && session.status === "expired" &&
    session.payment_status === "unpaid" && !order.paidAt &&
    ["pending", "cancelled"].includes(order.status);
}
