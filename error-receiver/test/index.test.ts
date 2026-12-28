import { env, exports } from "cloudflare:workers";
import { beforeEach, describe, expect, it } from "vitest";
import worker from "../src/index";

const event = {
  app: "api",
  error_class: "TypeError",
  file: "src/shop.ts",
  line: 12,
  method: "musicsForSale",
  route: "GET /api/v1/user/music/:id",
  detail: "Cannot read properties of undefined",
  commit: "a".repeat(40),
};

const report = (body: unknown) => exports.Reports.report(body);
const list = (key?: string) =>
  exports.default.fetch("https://example.com/errors", { headers: key ? { authorization: `Bearer ${key}` } : {} });
const rows = async () => (await env.DB.prepare("SELECT * FROM errors").all()).results;

beforeEach(async () => {
  await env.DB.exec("DELETE FROM errors");
});

describe("saving", () => {
  it("saves one error", async () => {
    expect(await report(event)).toBe(true);
    const { commit, ...same } = event;
    expect(await rows()).toEqual([
      { ...same, commit_sha: commit, count: 1, first_seen: expect.stringMatching(/^\d{4}-.*Z$/), last_seen: expect.any(String) },
    ]);
  });

  it("counts the same error in one row and keeps the latest details", async () => {
    await report(event);
    await env.DB.exec("UPDATE errors SET first_seen = '2026-01-01T00:00:00Z', last_seen = '2026-01-01T00:00:00Z'");
    for (let i = 0; i < 8; i++) await report(event);
    await report({ ...event, line: 20, route: null, detail: null, commit: null });
    const [row, ...others] = await rows();
    expect(others).toEqual([]);
    expect(row).toMatchObject({ count: 10, line: 20, route: null, detail: null, commit_sha: null, first_seen: "2026-01-01T00:00:00Z" });
    expect(row?.last_seen).not.toBe("2026-01-01T00:00:00Z");
  });

  it.each([
    ["error_class", "RangeError"],
    ["file", "src/user.ts"],
    ["method", "other"],
  ])("keeps errors apart when %s is different", async (key, value) => {
    await report(event);
    await report({ ...event, [key]: value });
    expect(await rows()).toHaveLength(2);
  });

  it.each(["$", "_a1", "<anonymous>"])("accepts the function name %s", async (method) => {
    expect(await report({ ...event, method })).toBe(true);
  });
});

describe("what may be sent", () => {
  const { line: _line, ...withoutLine } = event;
  it.each([
    ["nothing", undefined],
    ["null", null],
    ["text", "{}"],
    ["an array", [event]],
    ["a missing field", withoutLine],
    ["an unknown field", { ...event, message: "taro@example.com" }],
    ["an unknown app", { ...event, app: "other" }],
    ["a class name with a value in it", { ...event, error_class: "Error for taro@example.com" }],
    ["an absolute path", { ...event, file: "/Users/taro/src/shop.ts" }],
    ["a path that goes up", { ...event, file: "src/../secret.ts" }],
    ["a file outside src", { ...event, file: "node_modules/hono/index.js" }],
    ["a line that is text", { ...event, line: "12" }],
    ["line 0", { ...event, line: 0 }],
    ["a line with a fraction", { ...event, line: 1.5 }],
    ["a function name with a space", { ...event, method: "a taro" }],
    ["a route with a query", { ...event, route: "GET /api/v1/musics?email=taro@example.com" }],
    ["a route with an id in it", { ...event, route: "GET /api/v1/user/music/42" }],
    ["a detail with a name in it", { ...event, detail: "Cannot read properties of undefined (reading 'taro')" }],
    ["a detail with a second line", { ...event, detail: "Cannot read properties of undefined\ntaro@example.com" }],
    ["a commit that is not a hash", { ...event, commit: "main" }],
    ["a value that is too long", { ...event, method: "a".repeat(201) }],
  ])("refuses %s", async (_name, body) => {
    expect(await report(body)).toBe(false);
    expect(await rows()).toEqual([]);
  });
});

describe("from outside", () => {
  it.each(["", "test-read-key"])("nobody can send, with the key %j", async (key) => {
    for (const path of ["/errors", "/Reports", "/report"]) {
      const response = await exports.default.fetch(`https://example.com${path}`, {
        method: "POST",
        headers: { authorization: `Bearer ${key}` },
        body: JSON.stringify(event),
      });
      expect([404, 405]).toContain(response.status);
    }
    expect(await rows()).toEqual([]);
  });

  it("there is nothing at other addresses", async () => {
    expect((await exports.default.fetch("https://example.com/")).status).toBe(404);
  });
});

describe("reading", () => {
  it("lists what was saved, the latest first", async () => {
    await report(event);
    await env.DB.exec("UPDATE errors SET first_seen = '2026-01-01T00:00:00Z', last_seen = '2026-01-02T00:00:00Z'");
    await report({ ...event, method: "other" });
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
      "INSERT INTO errors (app, error_class, file, method, line) WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 501) SELECT 'api', 'E', 'src/a.ts', 'm' || i, 1 FROM n",
    );
    const { total, errors } = await (await list("test-read-key")).json<{ total: number; errors: unknown[] }>();
    expect([total, errors.length]).toEqual([501, 500]);
  });

  it.each([undefined, "test-read-kez", "test-read-key2", env.READ_KEY_SHA256])("refuses the key %s", async (key) => {
    await report(event);
    const response = await list(key);
    expect(response.status).toBe(401);
    expect(await response.text()).not.toContain("music");
  });

  it("refuses the key without Bearer", async () => {
    expect((await exports.default.fetch("https://example.com/errors", { headers: { authorization: "test-read-key" } })).status).toBe(401);
  });

  it.each([undefined, ""])("refuses everyone when its own key is %j", async (key) => {
    const broken = { ...env, READ_KEY_SHA256: key } as unknown as Env;
    const request = new Request("https://example.com/errors", { headers: { authorization: `Bearer ${key ?? "undefined"}` } });
    expect((await worker.fetch(request as Parameters<typeof worker.fetch>[0], broken)).status).toBe(401);
  });
});
