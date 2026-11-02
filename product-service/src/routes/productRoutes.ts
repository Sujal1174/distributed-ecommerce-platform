import { Router } from "express";
import { body, query } from "express-validator";
import {
  getProducts,
  getProductById,
  getCheckoutProduct,
  createProduct,
  updateProduct,
  deleteProduct,
  addReview,
} from "../controllers/productController";
import { getCategories, createCategory } from "../controllers/categoryController";
import { authenticate, authorize } from "../middlewares/auth";
import { upload } from "../utils/cloudinary";
import { asyncHandler, validateRequest } from "../middlewares/requestValidation";

const router = Router();

router.get("/products", [query("page").optional().isInt({ min: 1 }), query("limit").optional().isInt({ min: 1, max: 100 })], validateRequest, asyncHandler(getProducts));
router.get("/products/:id/checkout", asyncHandler(getCheckoutProduct));
router.get("/products/:id", asyncHandler(getProductById));

const featuredValidation = () => body("featured").optional().custom((value) => [true, false, "true", "false"].includes(value));
const comparePriceValidation = () => body("comparePrice").optional({ values: "null" }).isFloat({ min: 0 });

router.post(
  "/products",
  authenticate,
  authorize("ADMIN"),
  upload.array("images", 5),
  [
    body("name").isString().bail().trim().notEmpty().withMessage("Name is required"),
    body("slug").isString().bail().trim().notEmpty().withMessage("Slug is required"),
    body("description").isString().bail().trim().notEmpty().withMessage("Description is required"),
    body("price").isFloat({ min: 0 }).withMessage("Price must be positive"),
    body("stock").isInt({ min: 0 }).withMessage("Stock must be non-negative"),
    body("categoryId").isString().bail().trim().notEmpty().withMessage("Category is required"),
    featuredValidation(), comparePriceValidation(),
  ],
  validateRequest, asyncHandler(createProduct)
);

router.put(
  "/products/:id",
  authenticate,
  authorize("ADMIN"),
  upload.array("images", 5),
  [
    body("expectedVersion").custom((value) =>
      (typeof value === "number" || (typeof value === "string" && /^\d+$/.test(value))) &&
      Number.isInteger(Number(value)) && Number(value) >= 0 && Number(value) <= 2147483646
    ).withMessage("A valid expectedVersion is required"),
    body("name").optional().isString().bail().trim().notEmpty(),
    body("slug").optional().isString().bail().trim().notEmpty(),
    body("description").optional().isString().bail().trim().notEmpty(),
    body("price").optional().isFloat({ min: 0 }),
    body("stock").optional().isInt({ min: 0 }),
    body("categoryId").optional().isString().bail().trim().notEmpty(),
    featuredValidation(), comparePriceValidation(),
  ],
  validateRequest, asyncHandler(updateProduct)
);

router.delete(
  "/products/:id",
  authenticate,
  authorize("ADMIN"),
  asyncHandler(deleteProduct)
);

router.post(
  "/products/:id/reviews",
  authenticate,
  [
    body("rating").isInt({ min: 1, max: 5 }).withMessage("Rating must be 1-5"),
    body("comment").isString().bail().trim().notEmpty().withMessage("Comment is required"),
  ],
  validateRequest, asyncHandler(addReview)
);

router.get("/categories", asyncHandler(getCategories));
router.post(
  "/categories",
  authenticate,
  authorize("ADMIN"),
  [body("name").isString().bail().trim().notEmpty(), body("slug").isString().bail().trim().notEmpty()],
  validateRequest, asyncHandler(createCategory)
);

export default router;
