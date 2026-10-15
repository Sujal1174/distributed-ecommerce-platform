import { Resend } from "resend";
import nodemailer from "nodemailer";
import { logger } from "./logger";

export const sendEmail = async (
  to: string,
  subject: string,
  html: string
) => {
  const from = process.env.FROM_EMAIL || "noreply@ecommerce.com";
  const mode = process.env.EMAIL_TRANSPORT || "smtp";
  if (mode === "smtp") {
    const transport = nodemailer.createTransport({
      host: process.env.SMTP_HOST || "localhost",
      port: Number(process.env.SMTP_PORT || 1025),
      secure: false,
      connectionTimeout: 5000,
      socketTimeout: 5000,
    });
    await transport.sendMail({ from, to, subject, html });
  } else if (mode === "resend") {
    const resend = new Resend(process.env.RESEND_API_KEY || "");
    const result = await resend.emails.send({ from, to, subject, html });
    if (result.error) throw new Error(result.error.message);
  } else {
    throw new Error("Unsupported email transport");
  }
  logger.info(`Email sent: ${subject}`);
};
