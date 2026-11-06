import { Router } from "express";
import { body } from "express-validator";
import {
  createOrder,
  getCheckoutConfig,
  getOrders,
  getOrderById,
  updateOrderStatus,
  getOrderTracking,
  downloadInvoice,
  stripeWebhook,
  resumePayment,
  cancelPayment,
} from "../controllers/orderController";
import { authenticate, authorize } from "../middlewares/auth";
import { asyncHandler } from "../utils/asyncHandler";

const router = Router();

router.get("/checkout/config", getCheckoutConfig);

router.post(
  "/orders",
  authenticate,
  [
    body("items").isArray({ min: 1, max: 20 }).withMessage("Between 1 and 20 items required"),
    body("items.*.productId").isString().bail().trim().notEmpty(),
    body("items.*.name").isString().bail().trim().notEmpty(),
    body("items.*.price").custom((value) => typeof value === "number" && Number.isFinite(value) && value >= 0),
    body("items.*.quantity").custom((value) => Number.isSafeInteger(value) && value >= 1 && value <= 10000),
    body("shippingAddress").isObject().withMessage("Shipping address required"),
    body("shippingAddress.street").isString().bail().trim().notEmpty(),
    body("shippingAddress.city").isString().bail().trim().notEmpty(),
    body("shippingAddress.state").isString().bail().trim().notEmpty(),
    body("shippingAddress.zip").isString().bail().trim().notEmpty(),
    body("shippingAddress.country").isString().bail().trim().notEmpty(),
  ],
  asyncHandler(createOrder)
);

router.get("/orders", authenticate, asyncHandler(getOrders));
router.get("/orders/:id", authenticate, asyncHandler(getOrderById));
router.post("/orders/:id/payment", authenticate, asyncHandler(resumePayment));
router.post("/orders/:id/payment/cancel", authenticate, asyncHandler(cancelPayment));
router.get("/orders/:id/tracking", authenticate, asyncHandler(getOrderTracking));
router.get("/orders/:id/invoice", authenticate, asyncHandler(downloadInvoice));

router.put(
  "/orders/:id/status",
  authenticate,
  authorize("ADMIN"),
  [body("status").notEmpty().withMessage("Status is required")],
  asyncHandler(updateOrderStatus)
);

router.post("/webhook/stripe", asyncHandler(stripeWebhook));

export default router;
