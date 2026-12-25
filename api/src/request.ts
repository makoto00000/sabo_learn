import type { App } from "./session";

export const INVALID = { error: "不正なリクエスト" };

// What was sent as JSON. Empty when nothing was sent, or when it is not a JSON object.
export async function readBody(c: App): Promise<Record<string, unknown>> {
  const body: unknown = await c.req.json().catch(() => null);
  return typeof body === "object" && body !== null ? (body as Record<string, unknown>) : {};
}
