import { WorkerEntrypoint } from "cloudflare:workers";
import { type ErrorEvent, isErrorEvent } from "./event";

const MAX_ROWS = 500;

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

// total tells the reader when the list was cut.
async function list(db: D1Database) {
  const [rows, all] = await db.batch<Record<string, unknown>>([
    db.prepare("SELECT * FROM errors ORDER BY last_seen DESC, rowid DESC LIMIT ?").bind(MAX_ROWS),
    db.prepare("SELECT COUNT(*) AS total FROM errors"),
  ]);
  return { total: all?.results[0]?.total, errors: rows?.results };
}
