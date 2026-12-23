import { type ErrorEvent, isErrorEvent } from "./event";

const MAX_BYTES = 4096;

export default {
  async fetch(request, env): Promise<Response> {
    if (new URL(request.url).pathname !== "/errors") return reply(404, "Not found");
    if (request.method !== "POST") return reply(405, "Method not allowed");
    if (!allowed(request, env.INGEST_KEY)) return reply(401, "Unauthorized");

    const body = await request.arrayBuffer();
    if (body.byteLength > MAX_BYTES) return reply(413, "Too large");

    const event = parse(new TextDecoder().decode(body));
    // The answer does not repeat what was sent: the sender may log it.
    if (!isErrorEvent(event)) return reply(400, "Not in the expected form");

    await save(env.DB, event);
    return reply(202, "Accepted");
  },
} satisfies ExportedHandler<Env>;

const reply = (status: number, text: string) => new Response(text, { status });

// Compares in constant time, so that the key cannot be guessed from how long an answer takes.
function allowed(request: Request, key: string | undefined): boolean {
  if (!key) return false;
  const encoder = new TextEncoder();
  const sent = encoder.encode(request.headers.get("authorization") ?? "");
  const wanted = encoder.encode(`Bearer ${key}`);
  return sent.byteLength === wanted.byteLength
    ? crypto.subtle.timingSafeEqual(sent, wanted)
    : !crypto.subtle.timingSafeEqual(sent, sent);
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
