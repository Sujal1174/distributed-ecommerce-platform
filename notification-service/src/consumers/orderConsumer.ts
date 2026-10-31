import amqp from "amqplib";
import { OrderEvent } from "../types";
import { sendEmail } from "../utils/email";
import { NotificationModel } from "../models/Notification";
import { logger } from "../utils/logger";
import { recordEmailDelivery, recordNotificationEvent } from "../utils/metrics";
import {
  orderCreatedTemplate,
  paymentConfirmedTemplate,
  orderShippedTemplate,
  orderDeliveredTemplate,
} from "../templates/emails";

const RABBITMQ_URL =
  process.env.RABBITMQ_URL || "amqp://ecommerce:ecommerce123@localhost:5672";

const retryWithBackoff = async <T>(
  fn: () => Promise<T>,
  maxRetries = 3,
  delay = 1000
): Promise<T> => {
  for (let attempt = 1; attempt <= maxRetries; attempt++) {
    try {
      return await fn();
    } catch (error) {
      if (attempt === maxRetries) throw error;
      logger.warn(`Retry ${attempt}/${maxRetries} after ${delay}ms`);
      await new Promise((resolve) => setTimeout(resolve, delay * attempt));
    }
  }
  throw new Error("All retries exhausted");
};

const deliver = async (type: string, data: OrderEvent, subject: string, html: string) => {
  if (!data.customerEmail || !/^[^\s@]+@[^\s@]+$/.test(data.customerEmail)) {
    logger.warn(`No valid recipient for ${type}: ${data.orderId}`);
    recordEmailDelivery(type, "invalid_recipient");
    return;
  }
  const email = data.customerEmail;
  let status: "sent" | "failed" = "sent";
  try {
    await retryWithBackoff(() => sendEmail(email, subject, html));
  } catch (error) {
    status = "failed";
    logger.error(`Email delivery failed for ${type}: ${data.orderId}`, error);
  }
  recordEmailDelivery(type, status);
  await NotificationModel.create({ type, email, subject, html, metadata: data, status });
};

const handleOrderCreated = async (data: OrderEvent) => {
  logger.info(`Processing order.created: ${data.orderId}`);

  const html = orderCreatedTemplate({
    orderId: data.orderId,
    total: data.total || 0,
    items: data.items || [],
  });

  await deliver("order.created", data, `Order Received - #${data.orderId}`, html);
};

const handlePaymentConfirmed = async (data: OrderEvent) => {
  logger.info(`Processing payment.confirmed: ${data.orderId}`);

  const html = paymentConfirmedTemplate({ orderId: data.orderId });

  await deliver("payment.confirmed", data, `Payment Confirmed - #${data.orderId}`, html);
};

const handleOrderShipped = async (data: OrderEvent) => {
  logger.info(`Processing order.shipped: ${data.orderId}`);

  const html = orderShippedTemplate({
    orderId: data.orderId,
    trackingNumber: data.trackingNumber || "",
    estimatedDelivery: data.estimatedDelivery || "",
  });

  await deliver("order.shipped", data, `Your Order Has Shipped - #${data.orderId}`, html);
};

const handleOrderDelivered = async (data: OrderEvent) => {
  logger.info(`Processing order.delivered: ${data.orderId}`);

  const html = orderDeliveredTemplate({ orderId: data.orderId });

  await deliver("order.delivered", data, `Order Delivered - #${data.orderId}`, html);
};

export const startConsumer = async () => {
  const connection = await amqp.connect(RABBITMQ_URL);
  const channel = await connection.createChannel();

  await channel.assertExchange("orders", "topic", { durable: true });

  const queue = await channel.assertQueue("notifications", { durable: true });

  const routingKeys = [
    "order.created",
    "payment.confirmed",
    "order.shipped",
    "order.delivered",
  ];

  for (const key of routingKeys) {
    await channel.bindQueue(queue.queue, "orders", key);
  }

  const handlers: Record<string, (data: OrderEvent) => Promise<void>> = {
    "order.created": handleOrderCreated,
    "payment.confirmed": handlePaymentConfirmed,
    "order.shipped": handleOrderShipped,
    "order.delivered": handleOrderDelivered,
  };

  channel.consume(queue.queue, async (msg) => {
    if (!msg) return;

    const routingKey = msg.fields.routingKey;
    try {
      const data: OrderEvent = JSON.parse(msg.content.toString());
      logger.info(`Received event: ${routingKey}`, { orderId: data.orderId });
      const handler = handlers[routingKey];
      if (handler) {
        await handler(data);
      }
      channel.ack(msg);
      recordNotificationEvent(routingKey, "ack");
    } catch (error) {
      logger.error(`Error processing ${routingKey}:`, error);
      // Do not create an endless immediate requeue loop. Delivery failures
      // are recorded above; a durable retry/DLQ strategy is future work.
      channel.nack(msg, false, false);
      recordNotificationEvent(routingKey, "nack");
    }
  });

  logger.info("Notification consumer started");
};
