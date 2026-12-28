import { env, exports } from "cloudflare:workers";
import { beforeEach, describe, expect, it } from "vitest";
import worker from "../src/index";

const event = {
  app: "backend",
  error_class: "NoMethodError",
  file: "app/models/music.rb",
  line: 12,
  method: "ref",
  route: "GET /api/v1/user/music/:id",
  detail: "undefined method title for nil",
  commit: "a".repeat(40),
};

const apiEvent = {
  app: "api",
  error_class: "TypeError",
  file: "src/shop.ts",
  line: 12,
  method: "musicsForSale",
  route: "GET /api/v1/musics",
  detail: "Cannot read properties of undefined",
  commit: "a".repeat(40),
};

const request = (body: unknown, init: RequestInit = {}) =>
  new Request("https://example.com/errors", {
    method: "POST",
    headers: { authorization: "Bearer test-key" },
    body: typeof body === "string" ? body : JSON.stringify(body),
    ...init,
  });
const post = (body: unknown, init?: RequestInit) => exports.default.fetch(request(body, init));
const list = (key?: string) =>
  exports.default.fetch("https://example.com/errors", { headers: key ? { authorization: `Bearer ${key}` } : {} });
const rows = async () => (await env.DB.prepare("SELECT * FROM errors").all()).results;

beforeEach(async () => {
  await env.DB.exec("DELETE FROM errors");
});

describe("saving", () => {
  it("saves one error", async () => {
    expect((await post(event)).status).toBe(202);
    const { commit, ...same } = event;
    expect(await rows()).toEqual([
      { ...same, commit_sha: commit, count: 1, first_seen: expect.stringMatching(/^\d{4}-.*Z$/), last_seen: expect.any(String) },
    ]);
  });

  it("counts the same error in one row and keeps the latest details", async () => {
    await post(event);
    await env.DB.exec("UPDATE errors SET first_seen = '2026-01-01T00:00:00Z', last_seen = '2026-01-01T00:00:00Z'");
    for (let i = 0; i < 8; i++) await post(event);
    await post({ ...event, line: 20, route: null, detail: null, commit: null });
    const [row, ...others] = await rows();
    expect(others).toEqual([]);
    expect(row).toMatchObject({ count: 10, line: 20, route: null, detail: null, commit_sha: null, first_seen: "2026-01-01T00:00:00Z" });
    expect(row?.last_seen).not.toBe("2026-01-01T00:00:00Z");
  });

  it.each([
    ["error_class", "ActiveRecord::StatementInvalid"],
    ["file", "app/models/user.rb"],
    ["method", "other"],
  ])("keeps errors apart when %s is different", async (key, value) => {
    await post(event);
    await post({ ...event, [key]: value });
    expect(await rows()).toHaveLength(2);
  });

  it.each(["valid?", "name=", "[]", "<=>", "+", "<class:Music>", "<main>"])("accepts the Ruby method name %s", async (method) => {
    expect((await post({ ...event, method })).status).toBe(202);
  });
});

describe("who may send", () => {
  it.each([
    ["no key", {}],
    ["a wrong key of the same length", { authorization: "Bearer test-kez" }],
    ["a longer key", { authorization: "Bearer test-key2" }],
    ["the key without Bearer", { authorization: "test-key" }],
    ["the hash of the key", { authorization: `Bearer ${env.INGEST_KEY_SHA256}` }],
  ])("refuses %s", async (_name, headers) => {
    expect((await post(event, { headers: headers as Record<string, string> })).status).toBe(401);
    expect(await rows()).toEqual([]);
  });

  it.each([undefined, ""])("refuses everyone when its own key is %j", async (key) => {
    const broken = { ...env, INGEST_KEY_SHA256: key } as unknown as Env;
    const sent = request(event, { headers: { authorization: `Bearer ${key ?? "undefined"}` } });
    expect((await worker.fetch(sent as Parameters<typeof worker.fetch>[0], broken)).status).toBe(401);
    expect(await rows()).toEqual([]);
  });
});

describe("what may be sent", () => {
  const { line: _line, ...withoutLine } = event;
  it.each([
    ["text that is not JSON", "{"],
    ["null", null],
    ["an array", [event]],
    ["a missing field", withoutLine],
    ["an unknown field", { ...event, message: "taro@example.com" }],
    ["an unknown app", { ...event, app: "other" }],
    ["a class name with a value in it", { ...event, error_class: "Error for taro@example.com" }],
    ["an absolute path", { ...event, file: "/Users/taro/app/models/music.rb" }],
    ["a path that goes up", { ...event, file: "app/../../secret.rb" }],
    ["a file outside the app", { ...event, file: "vendor/bundle/x.rb" }],
    ["a line that is text", { ...event, line: "12" }],
    ["line 0", { ...event, line: 0 }],
    ["a line with a fraction", { ...event, line: 1.5 }],
    ["a method with a space", { ...event, method: "ref taro" }],
    ["a route with a query", { ...event, route: "GET /api/v1/musics?email=taro@example.com" }],
    ["a route with an id in it", { ...event, route: "GET /api/v1/user/music/42" }],
    ["a detail in another form", { ...event, detail: "undefined method title for #<User email: taro@example.com>" }],
    ["a detail with a second line", { ...event, detail: "undefined method title for nil\ntaro@example.com" }],
    ["a commit that is not a hash", { ...event, commit: "main" }],
    ["a value that is too long", { ...event, method: "a".repeat(201) }],
  ])("refuses %s", async (_name, body) => {
    const response = await post(body);
    expect(response.status).toBe(400);
    expect(await response.text()).not.toContain("taro");
    expect(await rows()).toEqual([]);
  });

  it("refuses a body that is too large", async () => {
    expect((await post(JSON.stringify(event) + " ".repeat(5000))).status).toBe(413);
    expect(await rows()).toEqual([]);
  });

  it("refuses other paths and methods", async () => {
    expect((await exports.default.fetch("https://example.com/")).status).toBe(404);
    expect((await exports.default.fetch("https://example.com/errors", { method: "PUT" })).status).toBe(405);
  });
});

describe("errors of the API, which come from its Worker and not over the internet", () => {
  const report = (body: unknown) => exports.Reports.report(body);

  it("saves one error without a key", async () => {
    expect(await report(apiEvent)).toBe(true);
    const { commit, ...same } = apiEvent;
    expect(await rows()).toEqual([expect.objectContaining({ ...same, commit_sha: commit, count: 1 })]);
  });

  it.each(["$", "_a1", "<anonymous>"])("accepts the JavaScript function name %s", async (method) => {
    expect(await report({ ...apiEvent, method })).toBe(true);
  });

  it.each([
    ["nothing", undefined],
    ["an unknown field", { ...apiEvent, message: "taro@example.com" }],
    ["the name of something every object has", { ...apiEvent, app: "constructor" }],
    ["a file of the other app", { ...apiEvent, file: "app/models/music.rb" }],
    ["a file outside src", { ...apiEvent, file: "node_modules/hono/index.js" }],
    ["a path that goes up", { ...apiEvent, file: "src/../a.ts" }],
    ["a function name of the other app", { ...apiEvent, method: "valid?" }],
    ["a function name with a space", { ...apiEvent, method: "a taro" }],
    ["a detail with a name in it", { ...apiEvent, detail: "Cannot read properties of undefined (reading 'taro')" }],
    ["a route with an id in it", { ...apiEvent, route: "GET /api/v1/user/music/42" }],
  ])("refuses %s", async (_name, body) => {
    expect(await report(body)).toBe(false);
    expect(await rows()).toEqual([]);
  });

  it("cannot be reached from outside without the key", async () => {
    for (const path of ["/errors", "/Reports", "/report"]) {
      const response = await exports.default.fetch(`https://example.com${path}`, { method: "POST", body: JSON.stringify(apiEvent) });
      expect([401, 404]).toContain(response.status);
    }
    expect(await rows()).toEqual([]);
  });
});

describe("reading", () => {
  it("lists what was saved, the latest first", async () => {
    await post(event);
    await env.DB.exec("UPDATE errors SET first_seen = '2026-01-01T00:00:00Z', last_seen = '2026-01-02T00:00:00Z'");
    await post({ ...event, method: "other" });
    const response = await list("test-read-key");
    expect(response.status).toBe(200);
    const { total, errors } = await response.json<{ total: number; errors: unknown[] }>();
    expect(total).toBe(2);
    const { commit, ...same } = event;
    expect(errors).toEqual([
      expect.objectContaining({ method: "other" }),
      { ...same, commit_sha: commit, count: 1, first_seen: "2026-01-01T00:00:00Z", last_seen: "2026-01-02T00:00:00Z" },
    ]);
  });

  it("says how many there are when the list is cut", async () => {
    await env.DB.exec(
      "INSERT INTO errors (app, error_class, file, method, line) WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 501) SELECT 'backend', 'E', 'app/a.rb', 'm' || i, 1 FROM n",
    );
    const { total, errors } = await (await list("test-read-key")).json<{ total: number; errors: unknown[] }>();
    expect([total, errors.length]).toEqual([501, 500]);
  });

  it.each([undefined, "test-read-kez", "test-key"])("refuses the key %s", async (key) => {
    await post(event);
    const response = await list(key);
    expect(response.status).toBe(401);
    expect(await response.text()).not.toContain("music");
  });

  it("does not let the reading key send", async () => {
    expect((await post(event, { headers: { authorization: "Bearer test-read-key" } })).status).toBe(401);
    expect(await rows()).toEqual([]);
  });
});
