import { WorkerEntrypoint } from "cloudflare:workers";
import { type ErrorEvent, isErrorEvent } from "./event";
import { isScreenError, type ScreenError } from "./screen_error";

const MAX_ROWS = 500;
// Anyone who logged in can send errors of the screens. D1 stops for the whole account, and so does the app, after
// 100,000 written rows in a day. With these, false errors cannot write more than about 200 * 100.
const MAX_SCREEN_ROWS = 200;
const MAX_COUNT = 100;
const FORGET_AFTER = "-7 days";

// What was saved, for .github/workflows/error_issues.yml. Nothing can be sent here.
export default {
  async fetch(request, env): Promise<Response> {
    if (new URL(request.url).pathname !== "/errors") return reply(404, "Not found");
    if (request.method !== "GET") return reply(405, "Method not allowed");
    return (await allowed(request, env.READ_KEY_SHA256)) ? Response.json(await list(env.DB)) : reply(401, "Unauthorized");
  },
} satisfies ExportedHandler<Env>;

// For the other Workers of this account, which call it through a binding (infra/api.tf). It has no address,
// so nobody else can call it and it needs no key.
export class Reports extends WorkerEntrypoint<Env> {
  async report(event: unknown): Promise<boolean> {
    if (!isErrorEvent(event)) return false;
    await save(this.env.DB, event);
    return true;
  }

  // True also when there was no room for it: whether there is room is not for the sender to know.
  async reportScreen(error: unknown): Promise<boolean> {
    if (!isScreenError(error)) return false;
    await saveScreen(this.env.DB, error);
    return true;
  }
}

const reply = (status: number, text: string) => new Response(text, { status });

// The Worker knows only the SHA-256 of the key, so that Terraform, which gives it this, never has the key either.
// A plain hash is enough because the key is random and long (infra/setup.sh).
async function allowed(request: Request, wanted: string | undefined): Promise<boolean> {
  const key = request.headers.get("authorization")?.match(/^Bearer (.+)$/)?.[1];
  if (!key || !/^[0-9a-f]{64}$/.test(wanted ?? "")) return false;
  const sent = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(key));
  return crypto.subtle.timingSafeEqual(sent, Uint8Array.from(wanted!.match(/../g)!, (hex) => parseInt(hex, 16)));
}

async function save(db: D1Database, event: ErrorEvent): Promise<void> {
  await db
    .prepare(
      `INSERT INTO errors (app, error_class, file, method, line, route, detail, commit_sha)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT (app, error_class, file, method) DO UPDATE SET
         line = excluded.line, route = excluded.route, detail = excluded.detail, commit_sha = excluded.commit_sha,
         count = count + 1, last_seen = excluded.last_seen`,
    )
    .bind(event.app, event.error_class, event.file, event.method, event.line, event.route, event.detail, event.commit)
    .run();
}

async function saveScreen(db: D1Database, error: ScreenError): Promise<void> {
  const key = [JSON.stringify(error.places), error.error_class, error.commit];
  await db.batch([
    db.prepare("DELETE FROM screen_errors WHERE last_seen < strftime('%Y-%m-%dT%H:%M:%SZ', 'now', ?)").bind(FORGET_AFTER),
    db
      .prepare(
        `INSERT INTO screen_errors (places, error_class, commit_sha, detail, screen)
         SELECT ?1, ?2, ?3, ?4, ?5
         WHERE (SELECT COUNT(*) FROM screen_errors) < ?6
            OR EXISTS (SELECT 1 FROM screen_errors WHERE places = ?1 AND error_class = ?2 AND commit_sha = ?3)
         ON CONFLICT (places, error_class, commit_sha) DO UPDATE SET
           detail = excluded.detail, screen = excluded.screen, count = count + 1, last_seen = excluded.last_seen
         WHERE count < ?7`,
      )
      .bind(...key, error.detail, error.screen, MAX_SCREEN_ROWS, MAX_COUNT),
  ]);
}

// total tells the reader when the list was cut, and full when new errors of the screens are no longer saved.
async function list(db: D1Database) {
  const [rows, all, screens] = await db.batch<Record<string, unknown>>([
    db.prepare("SELECT * FROM errors ORDER BY last_seen DESC, rowid DESC LIMIT ?").bind(MAX_ROWS),
    db.prepare("SELECT COUNT(*) AS total FROM errors"),
    db.prepare("SELECT * FROM screen_errors ORDER BY last_seen DESC"),
  ]);
  const ofScreens = screens!.results.map((row) => ({ ...row, places: JSON.parse(row.places as string) }));
  return {
    total: all?.results[0]?.total,
    errors: rows?.results,
    screens: { full: ofScreens.length >= MAX_SCREEN_ROWS, errors: ofScreens },
  };
}
