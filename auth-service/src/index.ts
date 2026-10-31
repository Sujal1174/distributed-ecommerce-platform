import express from "express";
import cors from "cors";
import helmet from "helmet";
import rateLimit from "express-rate-limit";
import dotenv from "dotenv";
import authRoutes from "./routes/authRoutes";
import { errorHandler } from "./middlewares/errorHandler";
import { logger } from "./utils/logger";
import { httpMetrics, startMetricsServer } from "./utils/metrics";

dotenv.config();

const app = express();
const PORT = process.env.PORT || 3001;

app.use(httpMetrics);
app.use(helmet());
app.use(cors({ origin: process.env.FRONTEND_URL || "http://localhost:3000", credentials: true }));
app.use(express.json());

// The private Compose deployment uses the gateway's shared IP-based limits.
// Keep the existing limiter when running this service standalone.
if (process.env.GATEWAY_RATE_LIMITING !== "true") {
  app.use(rateLimit({
    windowMs: 15 * 60 * 1000,
    max: 100,
    message: { error: "Too many requests, please try again later" },
  }));
}

app.use("/", authRoutes);

app.use(errorHandler);

app.listen(PORT, () => {
  logger.info(`Auth service running on port ${PORT}`);
  startMetricsServer();
});
