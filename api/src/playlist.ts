import { type Music, ownedMusics, showMusic } from "./items";
import { readBody } from "./request";
import type { App } from "./session";

export async function savePlaylist(c: App) {
  const { musicIds } = await readBody(c);
  if (isEmpty(musicIds)) return c.json({ status: 400, error: "Bad Request" }, 400);

  const db = c.env.DB;
  const userId = c.get("userId");
  const text = Array.isArray(musicIds) ? `[${musicIds.map((id) => JSON.stringify(id)).join(", ")}]` : String(musicIds);
  await db.prepare("UPDATE playlists SET music_order = ? WHERE user_id = ?").bind(text, userId).run();

  const order: number[] = JSON.parse(text);
  const { results } = await ownedMusics(db, userId).all<Music>();
  const musics = results.filter((music) => order.includes(music.id));

  const playlist = "(SELECT id FROM playlists WHERE user_id = ?)";
  await db.batch([
    db.prepare(`DELETE FROM playlist_musics WHERE playlist_id = ${playlist}`).bind(userId),
    ...musics.map((music) => db.prepare(`INSERT INTO playlist_musics (playlist_id, music_id) VALUES (${playlist}, ?)`).bind(userId, music.id)),
  ]);
  return c.json({ playlist: musics.sort((a, b) => order.indexOf(a.id) - order.indexOf(b.id)).map(showMusic) });
}

const isEmpty = (value: unknown) => value === undefined || value === null || value === "" || (Array.isArray(value) && value.length === 0);
