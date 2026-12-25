import { MUSIC, type Music, ownedMusics, ownedWallpapers, showMusic, WALLPAPER, type Wallpaper } from "./items";
import type { App } from "./session";

type User = {
  id: number; name: string; email: string; birthday: string | null; coin: number; provider: string; uid: string;
  solo_wallpaper_id: number | null; multi_wallpaper_id: number | null; is_new_user: number; created_at: string; updated_at: string;
};
type Playlist = { music_order: string };

export async function currentUser(c: App) {
  const db = c.env.DB;
  const of = (sql: string) => db.prepare(sql).bind(c.get("userId"));
  const [users, chosen, wallpapers, musics, playlists, listed] = (await db.batch([
    of("SELECT * FROM users WHERE id = ?"),
    of(`SELECT ${WALLPAPER} FROM users u JOIN wallpapers w ON w.id IN (u.solo_wallpaper_id, u.multi_wallpaper_id) WHERE u.id = ?`),
    ownedWallpapers(db, c.get("userId")),
    ownedMusics(db, c.get("userId")),
    of("SELECT music_order FROM playlists WHERE user_id = ?"),
    of(`SELECT ${MUSIC} FROM playlists l JOIN playlist_musics p ON p.playlist_id = l.id JOIN musics m ON m.id = p.music_id WHERE l.user_id = ?`),
  ])).map((result) => result.results) as [User[], Wallpaper[], Wallpaper[], Music[], Playlist[], Music[]];

  const user = users[0]!;
  const order: number[] = JSON.parse(playlists[0]!.music_order);
  const inPlaylist = new Set(listed.map((music) => music.id));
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
      musics: musics.map(showMusic),
      notSetMusics: musics.filter((music) => !inPlaylist.has(music.id)).map(showMusic),
      playlist: listed.sort((a, b) => order.indexOf(a.id) - order.indexOf(b.id)).map(showMusic),
    },
  });
}

// The names in this answer are not in camel case, unlike in currentUser. Rails answered so.
export async function finishGuide(c: App) {
  const db = c.env.DB;
  const id = c.get("userId");
  const [, users, musics] = await db.batch([
    db.prepare(`UPDATE users SET is_new_user = 0, updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE id = ? AND is_new_user = 1`).bind(id),
    db.prepare("SELECT * FROM users WHERE id = ?").bind(id),
    ownedMusics(db, id),
  ]);
  const user = users!.results[0] as User;
  return c.json({ user: { ...user, is_new_user: user.is_new_user === 1, musics: musics!.results.map(() => ({ ref: null })) } });
}
