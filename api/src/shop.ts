import type { Context } from "hono";
import { coinOf, setCoin } from "./coin";
import { MUSIC, type Music, ownedMusics, ownedWallpapers, showMusic, WALLPAPER, type Wallpaper } from "./items";
import { INVALID } from "./request";
import type { App } from "./session";

export async function musicsForSale(c: Context<{ Bindings: Env }>) {
  const { results } = await c.env.DB.prepare(`SELECT ${MUSIC} FROM musics m WHERE m.is_default = 0 ORDER BY m.id`).all<Music>();
  return c.json({ musics: results.map(showMusic) });
}

export async function wallpapersForSale(c: Context<{ Bindings: Env }>) {
  const { results } = await c.env.DB.prepare(
    `SELECT ${WALLPAPER} FROM wallpapers w WHERE w.is_default_solo = 0 AND w.is_default_multi = 0 ORDER BY w.id`,
  ).all<Wallpaper>();
  return c.json({ wallpapers: results });
}

export const buyMusic = (c: App) => buy<Music>(c, "music", ownedMusics, (musics) => ({ musics: musics.map(showMusic) }));
export const buyWallpaper = (c: App) => buy<Wallpaper>(c, "wallpaper", ownedWallpapers, (wallpapers) => ({ wallpapers }));

async function buy<Item extends { id: number }>(
  c: App,
  kind: "music" | "wallpaper",
  ownedBy: (db: D1Database, userId: number) => D1PreparedStatement,
  show: (owned: Item[]) => object,
) {
  const db = c.env.DB;
  const userId = c.get("userId");
  const id = Number(c.req.param("id"));

  const price = await db.prepare(`SELECT price FROM ${kind}s WHERE id = ?`).bind(id).first<number>("price");
  if (price === null) return c.json(INVALID, 400);

  const coin = (await coinOf(db, userId)) - price;
  if (coin < 0) return c.json({ error: `${-coin}コイン不足しています` }, 400);

  const { results } = await ownedBy(db, userId).all<Item>();
  if (results.some((item) => item.id === id)) return c.json({ error: "購入済みです" }, 400);

  const [, , owned] = await db.batch<Item>([
    db.prepare(`INSERT INTO ${kind}_purchases (user_id, ${kind}_id) VALUES (?, ?)`).bind(userId, id),
    setCoin(db, userId, coin),
    ownedBy(db, userId),
  ]);
  return c.json({ coin, ...show(owned!.results) });
}
