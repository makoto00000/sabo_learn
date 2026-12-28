import type { Context } from "hono";
import { Invalid, KeysUnavailable, verifyIdToken } from "./google";
import { giveCookie, startSession } from "./session";

type User = { id: number; name: string; email: string; birthday: string | null; coin: number };
type NewUser = { uid: string; name: string; email: string };

const EMAIL = /^[\w+\-.]+@[a-z\d-]+(\.[a-z\d-]+)*\.[a-z]+$/i;

// For the server of Next.js, which puts the token in a cookie itself
export const login = (c: Context<{ Bindings: Env }>) => logIn(c, (user, token) => c.json({ user: { ...user, token } }));

// For the browser, which must not see the token
export const loginWithCookie = (c: Context<{ Bindings: Env }>) =>
  logIn(c, (user, token) => {
    giveCookie(c, token);
    return c.json({ user });
  });

async function logIn(c: Context<{ Bindings: Env }>, answer: (user: Omit<User, "id">, token: string) => Response) {
  const failed = (status: 401 | 422 | 503, reason: string) => {
    console.warn(`Google login failed: ${reason}`);
    return c.json({ error: "ログインに失敗しました" }, status);
  };

  try {
    const body: unknown = await c.req.json().catch(() => null);
    const claims = await verifyIdToken((body as { id_token?: unknown } | null)?.id_token, c.env.GOOGLE_CLIENT_ID);
    const user = (await find(c.env.DB, claims.sub)) ?? (await register(c.env.DB, claims.sub, claims.name, claims.email));
    if (!user) return failed(422, "cannot register");

    const { name, email, birthday, coin } = user;
    return answer({ name, email, birthday, coin }, await startSession(c.env.DB, user.id));
  } catch (error) {
    if (error instanceof Invalid) return failed(401, error.message);
    if (error instanceof KeysUnavailable) return failed(503, error.message);
    throw error;
  }
}

const find = (db: D1Database, uid: string) =>
  db.prepare("SELECT id, name, email, birthday, coin FROM users WHERE provider = 'google' AND uid = ?").bind(uid).first<User>();

// null when the name or the address cannot be used
export async function register(db: D1Database, uid: string, name: unknown, email: unknown): Promise<User | null> {
  if (typeof name !== "string" || !name.trim()) return null;
  if (typeof email !== "string" || email.length > 255 || !EMAIL.test(email)) return null;
  try {
    await db.batch(insert(db, { uid, name, email: email.toLowerCase() }));
  } catch (error) {
    if (!String(error).includes("UNIQUE constraint failed: users.")) throw error;
    // Someone else has the address, or the same person has just been registered by another request.
  }
  return find(db, uid);
}

// A new user has the default wallpapers and musics from the start. All of it is saved, or none.
function insert(db: D1Database, { uid, name, email }: NewUser): D1PreparedStatement[] {
  const user = "(SELECT id FROM users WHERE provider = 'google' AND uid = ?1)";
  return [
    db
      .prepare(
        `INSERT INTO users (provider, uid, name, email, solo_wallpaper_id, multi_wallpaper_id) VALUES ('google', ?1, ?2, ?3,
           (SELECT MIN(id) FROM wallpapers WHERE is_default_solo = 1), (SELECT MIN(id) FROM wallpapers WHERE is_default_multi = 1))`,
      )
      .bind(uid, name, email),
    db
      .prepare(
        `INSERT INTO wallpaper_purchases (user_id, wallpaper_id)
           SELECT id, solo_wallpaper_id FROM users WHERE id = ${user}
           UNION ALL SELECT id, multi_wallpaper_id FROM users WHERE id = ${user}`,
      )
      .bind(uid),
    db.prepare(`INSERT INTO music_purchases (user_id, music_id) SELECT ${user}, id FROM musics WHERE is_default = 1 ORDER BY id`).bind(uid),
    db
      .prepare(
        `INSERT INTO playlists (user_id, music_order)
           SELECT ${user}, '[' || COALESCE(group_concat(id, ', ' ORDER BY id), '') || ']' FROM musics WHERE is_default = 1`,
      )
      .bind(uid),
    db
      .prepare(
        `INSERT INTO playlist_musics (playlist_id, music_id)
           SELECT (SELECT id FROM playlists WHERE user_id = ${user}), id FROM musics WHERE is_default = 1 ORDER BY id`,
      )
      .bind(uid),
  ];
}
