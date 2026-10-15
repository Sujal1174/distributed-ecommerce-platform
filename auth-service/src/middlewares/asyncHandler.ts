import { NextFunction, Request, RequestHandler, Response } from "express";

// Express 4 does not automatically forward rejected promises to error middleware.
export const asyncHandler = (
  handler: (req: Request, res: Response, next: NextFunction) => Promise<unknown>
): RequestHandler => (req, res, next) => {
  void Promise.resolve(handler(req, res, next)).catch(next);
};
