// What the browser and the server share when they start Sentry.
// Without dataCollection, Sentry 11 also sends cookies, headers and bodies.
export const sentryOptions = {
  dsn: "https://62bbdcc04a5aa812486b384c46998b2d@o4506750619090944.ingest.us.sentry.io/4507123759448064",
  tracesSampleRate: 1,
  dataCollection: {
    userInfo: false,
    cookies: false,
    httpHeaders: false,
    httpBodies: [],
    urlQueryParams: false,
    databaseQueryData: false,
    stackFrameVariables: false,
  },
};
