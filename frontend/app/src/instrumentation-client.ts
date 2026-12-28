// Next.js loads this in the browser before the page starts.
import * as Sentry from "@sentry/nextjs";
import { sentryOptions } from "./sentry.options";

if (process.env.NODE_ENV === "production") {
  Sentry.init({
    ...sentryOptions,
    replaysOnErrorSampleRate: 1.0,
    replaysSessionSampleRate: 0.1,
    integrations: [
      Sentry.replayIntegration({ maskAllText: true, blockAllMedia: true }),
    ],
  });
}

export const onRouterTransitionStart = Sentry.captureRouterTransitionStart;
