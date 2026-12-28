// Next.js calls this once when the server starts.
import * as Sentry from "@sentry/nextjs";
import { sentryOptions } from "./sentry.options";

export function register() {
  if (process.env.NODE_ENV === "production") {
    Sentry.init(sentryOptions);
  }
}

export const onRequestError = Sentry.captureRequestError;
