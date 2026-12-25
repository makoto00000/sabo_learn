import { WALLPAPER, type Wallpaper } from "./items";
import { INVALID, readBody } from "./request";
import type { App } from "./session";

export const setSoloWallpaper = (c: App) => setWallpaper(c, "solo");
export const setMultiWallpaper = (c: App) => setWallpaper(c, "multi");

async function setWallpaper(c: App, room: "solo" | "multi") {
  const id = Number((await readBody(c)).wallpaperId);
  const wallpaper = await c.env.DB.prepare(`SELECT ${WALLPAPER} FROM wallpapers w WHERE w.id = ?`).bind(id).first<Wallpaper>();
  if (!wallpaper) return c.json(INVALID, 400);

  await c.env.DB.prepare(`UPDATE users SET ${room}_wallpaper_id = ?, updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE id = ?`)
    .bind(wallpaper.id, c.get("userId"))
    .run();
  return c.json({ wallpaper });
}
