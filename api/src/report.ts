import { routePath } from "hono/route";
import type { ErrorEvent } from "../../error-receiver/src/event";
import { readBody } from "./request";
import type { App } from "./session";

// error-receiver, called directly and not over the internet. Terraform connects it (infra/api.tf); locally there is none.
export type ErrorReceiver = {
  report(event: ErrorEvent): Promise<boolean>;
  reportScreen(error: unknown): Promise<boolean>;
};

// Everything is in one file when it runs, so an error only says where it was in that file. places leads back to src/:
// from this line and column of the built file on, it is that line of files[file]. Without the last two, it is not our code.
type Place = [line: number, column: number] | [line: number, column: number, file: number, source: number];
export type Build = { commit: string; files: string[]; places: Place[] };

// build.mjs puts a Build here, as JSON.
const BUILD = "__BUILD__";
const readBuild = (): Build | undefined => (BUILD.startsWith("{") ? JSON.parse(BUILD) : undefined);

// Sends where the error happened, never its message: that can have a user's data in it.
export function report(error: Error, c: App): void {
  try {
    const receiver = c.env.ERRORS;
    const event = receiver && describeError(error, routeOf(c), readBuild());
    // After the answer, which must not wait for it.
    if (event) c.executionCtx.waitUntil(send(receiver.report(event)));
  } catch (failure) {
    notSent(failure);
  }
}

// An error of a screen, sent by the browser. error-receiver checks what may be in it.
export async function reportScreen(c: App) {
  const error = await readBody(c);
  if (c.env.ERRORS) c.executionCtx.waitUntil(send(c.env.ERRORS.reportScreen(error)));
  return c.body(null, 204);
}

export async function send(accepted: Promise<boolean>): Promise<void> {
  try {
    if (!(await accepted)) notSent("refused");
  } catch (failure) {
    notSent(failure);
  }
}

const notSent = (reason: unknown) => console.error("エラーを送れなかった:", reason);

// The path as it is written in index.ts, so without ids. An address that is not there matches only a pattern with *.
function routeOf(c: App): string | null {
  const path = routePath(c, -1);
  return path && !path.includes("*") ? `${c.req.method} ${path}` : null;
}

// Nothing when it did not pass through our code: then there is no place to look at.
export function describeError(error: Error, route: string | null, build: Build | undefined): ErrorEvent | undefined {
  if (!build) return undefined;
  for (const frame of framesOf(error)) {
    const [, name, line, column] = frame.match(/^\s+at (?:async )?(?:new )?(?:(.*) \()?(?:\S*\/)?index\.js:(\d+):(\d+)\)?$/) ?? [];
    const place = build.places.findLast((p) => p[0] < Number(line) || (p[0] === Number(line) && p[1] <= Number(column)));
    if (place?.length !== 4) continue;
    return {
      app: "api",
      error_class: error.constructor.name,
      file: build.files[place[2]]!,
      line: place[3],
      method: name?.match(/^(?:[\w$]+\.)*([A-Za-z_$][\w$]*)(?: \[as .*\])?$/)?.[1] ?? "<anonymous>",
      route,
      detail: error.message.match(/^Cannot read properties of (undefined|null)(?= \(reading )/)?.[0] ?? null,
      commit: build.commit,
    };
  }
  return undefined;
}

// The stack starts with the message, which can have lines that look like places.
function framesOf({ stack, message }: Error): string[] {
  const start = stack?.indexOf(message) ?? -1;
  return start < 0 ? [] : stack!.slice(start + message.length).split("\n");
}
