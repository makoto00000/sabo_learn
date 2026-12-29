import { env } from "cloudflare:workers";
import { beforeEach, describe, expect, it } from "vitest";
import expected from "../../contract/expected.json";
import contract from "../../contract/requests.json";
import app from "../src/index";
import { startSession } from "../src/session";
import { fromGoogle, idToken, serveGoogleKeys } from "./google";

// expected.json is what Rails, which this API replaced, did with the same requests. Only the answers to a login are
// different: Rails gave the token to a server, and this API moves the browser to a page.
type Row = Record<string, unknown>;
type Tables = Record<string, Row[]>;
type Request = { name: string; google?: Row; form?: Record<string, string>; method?: string; path?: string; body?: unknown; as?: number; authorization?: string };

const COMPARED: Record<string, string[]> = {
  users: ["id", "name", "email", "birthday", "coin", "provider", "uid", "solo_wallpaper_id", "multi_wallpaper_id", "is_new_user"],
  wallpaper_purchases: ["user_id", "wallpaper_id"],
  music_purchases: ["user_id", "music_id"],
  playlists: ["id", "user_id", "name", "music_order"],
  playlist_musics: ["playlist_id", "music_id"],
};

beforeEach(async () => {
  serveGoogleKeys();
  const tables: Tables = contract.tables;
  await env.DB.batch([
    ...["playlist_musics", "playlists", "music_purchases", "wallpaper_purchases", "sessions", "users", "musics", "wallpapers"].map((table) =>
      env.DB.prepare(`DELETE FROM ${table}`),
    ),
    ...Object.entries(tables).flatMap(([table, rows]) =>
      rows.map((row) =>
        env.DB.prepare(`INSERT INTO ${table} (${Object.keys(row)}) VALUES (${Object.keys(row).map(() => "?")})`).bind(
          ...Object.values(row).map((v) => (typeof v === "boolean" ? Number(v) : v)),
        ),
      ),
    ),
  ]);
});

async function send(request: Request): Promise<Response> {
  const form = request.google ? { credential: await idToken(request.google) } : request.form;
  if (form) return fromGoogle({ ...form, g_csrf_token: "word" });
  const authorization = request.as ? `Bearer ${await startSession(env.DB, request.as)}` : request.authorization;
  return fetchApp(request.method!, request.path!, request.body, authorization);
}

const fetchApp = async (method: string, path: string, body?: unknown, authorization?: string) =>
  app.request(
    path,
    { method, headers: { "content-type": "application/json", ...(authorization && { authorization }) }, body: body === undefined ? undefined : JSON.stringify(body) },
    env,
  );

async function rows(): Promise<Tables> {
  const tables = Object.entries(COMPARED).map(async ([table, columns]) => {
    const { results } = await env.DB.prepare(`SELECT ${columns} FROM ${table} ORDER BY id`).all<Row>();
    return [table, results.map((row) => ("is_new_user" in row ? { ...row, is_new_user: row.is_new_user === 1 } : row))] as const;
  });
  return Object.fromEntries(await Promise.all(tables));
}

const without = (some: Row[], others: Row[]) => {
  const seen = new Set(others.map((row) => JSON.stringify(row)));
  return some.filter((row) => !seen.has(JSON.stringify(row)));
};

function difference(some: Tables, others: Tables, before: Tables): Tables {
  const hide = (row: Row, table: string) => {
    const copy = { ...row };
    for (const [of, column, name] of [["users", "user_id", "<new user>"], ["playlists", "playlist_id", "<new playlist>"]] as const) {
      const key = table === of ? "id" : column;
      if (key in copy && !before[of]!.some((known) => known.id === copy[key])) copy[key] = name;
    }
    return copy;
  };
  const changed = Object.keys(COMPARED).map((table) => [table, without(some[table]!, others[table]!).map((row) => hide(row, table))] as const);
  return Object.fromEntries(changed.filter(([, list]) => list.length > 0));
}

const normalize = (text: string) =>
  JSON.parse(text, (key, value) => {
    return typeof value === "string" && /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$/.test(value) ? "<time>" : value;
  });

describe("the same as Rails", () => {
  it.each(contract.requests as Request[])("$name", async (request) => {
    const before = await rows();
    const response = await send(request);
    const after = await rows();
    expect({
      status: response.status,
      body: response.status === 303 ? { location: response.headers.get("location") } : normalize(await response.text()),
      added: difference(after, before, before),
      removed: difference(before, after, before),
    }).toEqual((expected as Record<string, unknown>)[request.name]);
  });
});
