import "@/app/styles/globals.css";
import "ress";
import * as Sentry from "@sentry/react";
import { RouterProvider } from "@tanstack/react-router";
import { createRoot } from "react-dom/client";
import { startAnalytics } from "./analytics";
import { router } from "./router";

if (import.meta.env.PROD) {
  Sentry.init({
    dsn: "https://62bbdcc04a5aa812486b384c46998b2d@o4506750619090944.ingest.us.sentry.io/4507123759448064",
    tracesSampleRate: 1,
    // Without this, Sentry 11 also sends cookies, headers and bodies.
    dataCollection: {
      userInfo: false,
      cookies: false,
      httpHeaders: false,
      httpBodies: [],
      urlQueryParams: false,
      databaseQueryData: false,
      stackFrameVariables: false,
    },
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
