import type { Context } from "hono";
import type { Variables } from "./session";

type User = {
  id: number; name: string; email: string; birthday: string | null; coin: number; provider: string; uid: string;
  solo_wallpaper_id: number | null; multi_wallpaper_id: number | null; is_new_user: number; created_at: string; updated_at: string;
};
type Wallpaper = { id: number; title: string; src: string; price: number };
type Music = { id: number; title: string; artist: string; src: string; image: string | null; price: number };
type Playlist = { music_order: string };

const WALLPAPER = "w.id, w.title, w.src, w.price";
const MUSIC = "m.id, m.title, m.artist, m.src, m.image, m.price";

export async function currentUser(c: Context<{ Bindings: Env; Variables: Variables }>) {
  const db = c.env.DB;
  const of = (sql: string) => db.prepare(sql).bind(c.get("userId"));
  const [users, chosen, wallpapers, musics, playlists, listed] = (await db.batch([
    of("SELECT * FROM users WHERE id = ?"),
    of(`SELECT ${WALLPAPER} FROM users u JOIN wallpapers w ON w.id IN (u.solo_wallpaper_id, u.multi_wallpaper_id) WHERE u.id = ?`),
    of(`SELECT ${WALLPAPER} FROM wallpaper_purchases p JOIN wallpapers w ON w.id = p.wallpaper_id WHERE p.user_id = ? ORDER BY p.id`),
    of(`SELECT ${MUSIC} FROM music_purchases p JOIN musics m ON m.id = p.music_id WHERE p.user_id = ? ORDER BY p.id`),
    of("SELECT music_order FROM playlists WHERE user_id = ?"),
    of(`SELECT ${MUSIC} FROM playlists l JOIN playlist_musics p ON p.playlist_id = l.id JOIN musics m ON m.id = p.music_id WHERE l.user_id = ?`),
  ])).map((result) => result.results) as [User[], Wallpaper[], Wallpaper[], Music[], Playlist[], Music[]];

  const user = users[0]!;
  const order: number[] = JSON.parse(playlists[0]!.music_order);
  const inPlaylist = new Set(listed.map((music) => music.id));
  // The screen puts the player's element in ref.
  const show = (music: Music) => ({ ...music, ref: null });
  const wallpaper = (id: number | null) => chosen.find((w) => w.id === id) ?? null;

  return c.json({
    user: {
      id: user.id,
      name: user.name,
      email: user.email,
      birthday: user.birthday,
      coin: user.coin,
      provider: user.provider,
      uid: user.uid,
      soloWallpaperId: user.solo_wallpaper_id,
      multiWallpaperId: user.multi_wallpaper_id,
      isNewUser: user.is_new_user === 1,
      createdAt: user.created_at,
      updatedAt: user.updated_at,
      soloWallpaper: wallpaper(user.solo_wallpaper_id),
      multiWallpaper: wallpaper(user.multi_wallpaper_id),
      wallpapers,
      musics: musics.map(show),
      notSetMusics: musics.filter((music) => !inPlaylist.has(music.id)).map(show),
      playlist: listed.sort((a, b) => order.indexOf(a.id) - order.indexOf(b.id)).map(show),
    },
  });
}
