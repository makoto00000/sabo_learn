import { WorkerEntrypoint } from "cloudflare:workers";
import { type ErrorEvent, isErrorEvent } from "./event";

const MAX_BYTES = 4096;
const MAX_ROWS = 500;

export default {
  async fetch(request, env): Promise<Response> {
    if (new URL(request.url).pathname !== "/errors") return reply(404, "Not found");
    // The two keys are separate: the one on the server that sends errors cannot read them.
    if (request.method === "GET") {
      return (await allowed(request, env.READ_KEY_SHA256)) ? Response.json(await list(env.DB)) : reply(401, "Unauthorized");
    }
    if (request.method !== "POST") return reply(405, "Method not allowed");
    if (!(await allowed(request, env.INGEST_KEY_SHA256))) return reply(401, "Unauthorized");

    const body = await request.arrayBuffer();
    if (body.byteLength > MAX_BYTES) return reply(413, "Too large");

    const event = parse(new TextDecoder().decode(body));
    // The answer does not repeat what was sent: the sender may log it.
    if (!isErrorEvent(event)) return reply(400, "Not in the expected form");

    await save(env.DB, event);
    return reply(202, "Accepted");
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

// The Worker knows only the SHA-256 of each key, so that Terraform, which gives it these, never has a key either.
// A plain hash is enough because the keys are random and long (infra/setup.sh).
async function allowed(request: Request, wanted: string | undefined): Promise<boolean> {
  const key = request.headers.get("authorization")?.match(/^Bearer (.+)$/)?.[1];
  if (!key || !/^[0-9a-f]{64}$/.test(wanted ?? "")) return false;
  const sent = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(key));
  return crypto.subtle.timingSafeEqual(sent, Uint8Array.from(wanted!.match(/../g)!, (hex) => parseInt(hex, 16)));
}

function parse(text: string): unknown {
  try {
    return JSON.parse(text);
  } catch {
    return undefined;
  }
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
