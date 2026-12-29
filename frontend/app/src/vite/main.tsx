import "@/app/styles/globals.css";
import "ress";
import * as Sentry from "@sentry/react";
import { RouterProvider } from "@tanstack/react-router";
import { createRoot } from "react-dom/client";
import { sentryOptions } from "@/sentry.options";
import { startAnalytics } from "./analytics";
import { router } from "./router";

if (process.env.NODE_ENV === "production") {
  // The same as src/instrumentation-client.ts
  Sentry.init({
    ...sentryOptions,
    replaysOnErrorSampleRate: 1.0,
    replaysSessionSampleRate: 0.1,
    integrations: [
      Sentry.tanstackRouterBrowserTracingIntegration(router),
      Sentry.replayIntegration({ maskAllText: true, blockAllMedia: true }),
    ],
  });
  startAnalytics();
}

// Until the first page has its data, index.html shows a dark screen.
void router.load().then(() => createRoot(document.getElementById("root")!).render(<RouterProvider router={router} />));
