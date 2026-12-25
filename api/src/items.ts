// What the shop sells: musics and wallpapers
export type Wallpaper = { id: number; title: string; src: string; price: number };
export type Music = { id: number; title: string; artist: string; src: string; image: string | null; price: number };

export const WALLPAPER = "w.id, w.title, w.src, w.price";
export const MUSIC = "m.id, m.title, m.artist, m.src, m.image, m.price";

// The screen puts the player's element in ref.
export const showMusic = (music: Music) => ({ ...music, ref: null });

export const ownedWallpapers = (db: D1Database, userId: number) =>
  db.prepare(`SELECT ${WALLPAPER} FROM wallpaper_purchases p JOIN wallpapers w ON w.id = p.wallpaper_id WHERE p.user_id = ? ORDER BY p.id`).bind(userId);

export const ownedMusics = (db: D1Database, userId: number) =>
  db.prepare(`SELECT ${MUSIC} FROM music_purchases p JOIN musics m ON m.id = p.music_id WHERE p.user_id = ? ORDER BY p.id`).bind(userId);
