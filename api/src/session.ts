import type { Context, Next } from "hono";

export type Variables = { userId: number };
export type App = Context<{ Bindings: Env; Variables: Variables }>;

// As long as the cookie in which the frontend keeps the token (frontend/app/src/app/utils/Cookie.ts)
const LIFETIME = 24 * 60 * 60 * 1000;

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

export async function authenticate(c: App, next: Next) {
  const token = c.req.header("authorization")?.split(" ")[1];
  const session =
    token &&
    (await c.env.DB.prepare("SELECT user_id FROM sessions WHERE token_hash = ? AND expires_at > ?")
      .bind(await hash(token), new Date().toISOString())
      .first<{ user_id: number }>());
  if (!session) return c.json({ error: "Unauthorized" }, 401);
  c.set("userId", session.user_id);
  await next();
}

const hash = async (token: string) => new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(token))).toHex();
