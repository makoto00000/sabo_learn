import type { Context, Next } from "hono";
import { deleteCookie, getCookie, setCookie } from "hono/cookie";

export type Variables = { userId: number };
export type App = Context<{ Bindings: Env; Variables: Variables }>;

const LIFETIME = 24 * 60 * 60 * 1000;
const COOKIE = "token";

// The token is random and only its hash is saved, so there is no key to keep secret.
export async function startSession(db: D1Database, userId: number): Promise<string> {
  const token = crypto.getRandomValues(new Uint8Array(32)).toHex();
  const now = Date.now();
  await db.batch([
    db.prepare("DELETE FROM sessions WHERE user_id = ? AND expires_at <= ?").bind(userId, new Date(now).toISOString()),
    db
      .prepare("INSERT INTO sessions (token_hash, user_id, expires_at) VALUES (?, ?, ?)")
      .bind(await hash(token), userId, new Date(now + LIFETIME).toISOString()),
  ]);
  return token;
}

export const giveCookie = (c: Context, token: string) =>
  setCookie(c, COOKIE, token, { path: "/", httpOnly: true, secure: true, sameSite: "Lax", maxAge: LIFETIME / 1000 });

export async function logOut(c: Context<{ Bindings: Env }>) {
  const token = getCookie(c, COOKIE);
  if (token) await c.env.DB.prepare("DELETE FROM sessions WHERE token_hash = ?").bind(await hash(token)).run();
  deleteCookie(c, COOKIE, { path: "/", secure: true });
  return c.body(null, 204);
}

// The browser adds the cookie to a request by itself, even when another site makes it. Only our own page may change
// something that way. A page cannot change these two headers. Sec-Fetch-Site is missing in old browsers.
export async function fromOurPage(c: Context, next: Next) {
  const site = c.req.header("sec-fetch-site");
  const ours = site ? site === "same-origin" : c.req.header("origin") === new URL(c.req.url).origin;
  if (!ours) return c.json({ error: "Forbidden" }, 403);
  await next();
}

// The token comes in the cookie from the browser, and in the header from a script such as infra/measure_api.mjs.
// The browser never adds that header by itself, so only the cookie needs fromOurPage.
export async function authenticate(c: App, next: Next) {
  const header = c.req.header("authorization");
  const token = header === undefined ? getCookie(c, COOKIE) : header.split(" ")[1];
  const session =
    token &&
    (await c.env.DB.prepare("SELECT user_id FROM sessions WHERE token_hash = ? AND expires_at > ?")
      .bind(await hash(token), new Date().toISOString())
      .first<{ user_id: number }>());
  if (!session) return c.json({ error: "Unauthorized" }, 401);
  c.set("userId", session.user_id);
  if (header === undefined && c.req.method !== "GET") return fromOurPage(c, next);
  await next();
}

const hash = async (token: string) => new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(token))).toHex();
