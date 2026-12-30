import type { RootOptions } from "react-dom/client";
import { router } from "@/router";

// Says where an error happened, never its message: that can have a user's data in it. What may be sent is checked in
// error-receiver/src/screen_error.ts. The files are the built ones: only the deploy keeps what leads back to src/.
type Place = [file: string, line: number, column: number];
const MAX_PLACES = 10;
const MAX_SENT = 5;

export function describeError(error: unknown, componentStack: string | null | undefined, commit: string) {
  const ofBrowser = error instanceof DOMException;
  if (!ofBrowser && !(error instanceof Error)) return undefined;
  const react = error.message.match(/^Minified React error #\d+/)?.[0];
  const stack = placesIn(error.stack);
  // When React itself failed, its own places fill the stack. The components around it are ours.
  const places = react ? [...placesIn(componentStack).slice(0, MAX_PLACES / 2), ...stack.slice(0, MAX_PLACES / 2)] : stack.slice(0, MAX_PLACES);
  // An extension of the browser, for example
  if (places.length === 0) return undefined;
  return {
    error_class: ofBrowser || error.name in window ? error.name : "Error",
    detail: react ?? readOfNothing(error.message),
    screen: location.pathname in router.routesByPath ? location.pathname : null,
    places,
    commit,
  };
}

const placesIn = (stack: string | null | undefined): Place[] =>
  [...(stack ?? "").matchAll(/(?:^|[\s(@])(https?:\/\/[^\s/]+)\/assets\/([\w-]+\.js):(\d+):(\d+)/gm)]
    .filter(([, origin]) => origin === location.origin)
    .map(([, , file, line, column]) => [file!, Number(line), Number(column)]);

// Chrome, Safari and Firefox
function readOfNothing(message: string): string | null {
  const [, ...found] =
    message.match(/^(?:Cannot read properties of (undefined|null) \(|(undefined|null) is not an object \(|can't access property .* is (undefined|null)$)/) ?? [];
  const nothing = found.find(Boolean);
  return nothing ? `Cannot read properties of ${nothing}` : null;
}

// Without a commit, which only the deploy gives, nothing is sent: errors in tests are not errors of the app.
export function startReports(commit: string | undefined) {
  const sent = new Set<string>();
  const send = (error: unknown, componentStack?: string | null) => {
    const described = commit && describeError(error, componentStack, commit);
    if (!described) return;
    const body = JSON.stringify(described);
    if (sent.has(body) || sent.size >= MAX_SENT) return;
    sent.add(body);
    // It may be the last thing before the page closes. A failure must not become a new error.
    fetch("/api/v1/user/errors", { method: "POST", keepalive: true, headers: { "content-type": "application/json" }, body }).catch(() => {});
  };
  const onError = (event: ErrorEvent) => send(event.error);
  const onRejection = (event: PromiseRejectionEvent) => send(event.reason);
  addEventListener("error", onError);
  addEventListener("unhandledrejection", onRejection);

  // For createRoot: what the router catches to show "An unexpected error has occurred." does not reach the window.
  const caught: NonNullable<RootOptions["onCaughtError"]> = (error, { componentStack }) => {
    console.error(error);
    send(error, componentStack);
  };
  const stop = () => {
    removeEventListener("error", onError);
    removeEventListener("unhandledrejection", onRejection);
  };
  return { caught, stop };
}
