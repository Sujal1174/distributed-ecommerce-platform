import { ErrorRequestHandler } from "express";
import { Prisma } from "@prisma/client";
import { logger } from "../utils/logger";

export const errorHandler: ErrorRequestHandler = (err, _req, res, next) => {
  if (res.headersSent) return next(err);
  if (err instanceof Prisma.PrismaClientKnownRequestError) {
    if (err.code === "P2002") return res.status(409).json({ error: "Unique value already exists" });
    if (err.code === "P2003") return res.status(400).json({ error: "Invalid related record" });
    if (err.code === "P2025") return res.status(404).json({ error: "Record not found" });
  }
  logger.error("Product request failed", err);
  return res.status(500).json({ error: "Internal server error" });
};
