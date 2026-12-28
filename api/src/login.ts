import type { Context } from "hono";
import { getCookie } from "hono/cookie";
import { Invalid, KeysUnavailable, verifyIdToken } from "./google";
import { giveCookie, startSession } from "./session";

type User = { id: number; name: string; email: string; birthday: string | null; coin: number };
type NewUser = { uid: string; name: string; email: string };

const EMAIL = /^[\w+\-.]+@[a-z\d-]+(\.[a-z\d-]+)*\.[a-z]+$/i;
const FAILED = "/login?failed";

// For the server of Next.js, which puts the token in a cookie itself
export async function login(c: Context<{ Bindings: Env }>) {
  const body: unknown = await c.req.json().catch(() => null);
  const result = await logIn(c.env, (body as { id_token?: unknown } | null)?.id_token);
  if ("status" in result) return c.json({ error: "ログインに失敗しました" }, result.status);

  const { name, email, birthday, coin } = result.user;
  return c.json({ user: { name, email, birthday, coin, token: result.token } });
}

// Where Google moves the browser after a login. It sends the ID token as a form, so the answer is a page to go to.
// https://developers.google.com/identity/gsi/web/guides/verify-google-id-token
export async function loginFromGoogle(c: Context<{ Bindings: Env }>) {
  const form = await c.req.parseBody().catch(() => ({}) as Record<string, unknown>);
  // The script of Google puts the same word in a cookie and in the form. Another site cannot read or write our cookie.
  const word = getCookie(c, "g_csrf_token");
  if (!word || form.g_csrf_token !== word) return c.redirect(FAILED, 303);

  const result = await logIn(c.env, form.credential);
  if ("status" in result) return c.redirect(FAILED, 303);
  giveCookie(c, result.token);
  return c.redirect("/", 303);
}

async function logIn(env: Env, idToken: unknown): Promise<{ user: User; token: string } | { status: 401 | 422 | 503 }> {
  const failed = (status: 401 | 422 | 503, reason: string) => {
    console.warn(`Google login failed: ${reason}`);
    return { status };
  };

  try {
    const claims = await verifyIdToken(idToken, env.GOOGLE_CLIENT_ID);
    const user = (await find(env.DB, claims.sub)) ?? (await register(env.DB, claims.sub, claims.name, claims.email));
    if (!user) return failed(422, "cannot register");
    return { user, token: await startSession(env.DB, user.id) };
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
