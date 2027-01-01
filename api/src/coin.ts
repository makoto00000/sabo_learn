import { INVALID, readBody } from "./request";
import type { App } from "./session";

export async function addCoin(c: App) {
  const { coin } = await readBody(c);
  if (coin === undefined || coin === null || coin === false) return c.json(INVALID, 400);

  const prevCoin = await coinOf(c.env.DB, c.get("userId"));
  const next = prevCoin + (Math.trunc(Number(coin)) || 0);
  // Writes only when it changes, and answers what is saved. No row comes back when the user already has `next` coins.
  const saved = await c.env.DB.prepare(
    "UPDATE users SET coin = ?1, updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE id = ?2 AND coin <> ?1 RETURNING coin",
  )
    .bind(next, c.get("userId"))
    .first<{ coin: number }>();
  return c.json({ coin: saved ? saved.coin : next, prevCoin });
}

export const coinOf = async (db: D1Database, userId: number) =>
  (await db.prepare("SELECT coin FROM users WHERE id = ?").bind(userId).first<number>("coin"))!;

export const setCoin = (db: D1Database, userId: number, coin: number) =>
  db.prepare("UPDATE users SET coin = ?, updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE id = ?").bind(coin, userId);
