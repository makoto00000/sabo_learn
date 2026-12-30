// Runs the two Workers as they are deployed (npm run build in api/ and error-receiver/) and breaks the API.
// Only here can one see that an error is reported with its place in src/: the tests in Vitest do not run the built file.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { after, before, beforeEach, test } from "node:test";
import { createTestHarness } from "wrangler";

const folder = new URL("../", import.meta.url);
const read = (path) => readFileSync(new URL(path, folder), "utf8");
const commit = execFileSync("git", ["log", "-1", "--format=%H", "--", "."], { cwd: folder, encoding: "utf8" }).trim();
const lineOf = (file, text) => read(file).split("\n").findIndex((line) => line.includes(text)) + 1;

const server = createTestHarness({
  workers: [
    // The settings of infra/api.tf
    {
      config: {
        name: "sabo-learn-api",
        main: new URL("dist/index.js", folder).pathname,
        no_bundle: true,
        compatibility_date: read("wrangler.jsonc").match(/"compatibility_date": "([\d-]+)"/)[1],
        vars: { GOOGLE_CLIENT_ID: "" },
        d1_databases: [{ binding: "DB", database_name: "sabo-learn", database_id: "api", migrations_dir: new URL("migrations", folder).pathname }],
        services: [{ binding: "ERRORS", service: "error-receiver", entrypoint: "Reports" }],
      },
    },
    {
      configPath: new URL("../error-receiver/wrangler.jsonc", folder),
      prebuiltWorkerDir: new URL("../error-receiver/dist", folder),
      secrets: { READ_KEY_SHA256: "" },
    },
  ],
});
let api, errors;

before(async () => {
  await server.listen();
  const workers = ["sabo-learn-api", "error-receiver"].map((name) => server.getWorker(name));
  for (const worker of workers) await worker.applyD1Migrations("DB");
  [api, errors] = await Promise.all(workers.map(async (worker) => (await worker.getEnv()).DB));
});
after(() => server.close());
beforeEach(() => errors.exec("DELETE FROM errors; DELETE FROM screen_errors"));

const saved = async (table = "errors") => (await errors.prepare(`SELECT * FROM ${table}`).all()).results;
async function waitForErrors(table) {
  for (let i = 0; i < 50; i++) {
    const rows = await saved(table);
    if (rows.length > 0) return rows;
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
  return [];
}

test("a request that works reports nothing", async () => {
  assert.equal((await server.fetch("/api/v1/musics")).status, 200);
  assert.equal((await server.fetch("/api/v1/user")).status, 401);
  assert.deepEqual(await saved(), []);
});

test("an error is saved with its place in the source", async () => {
  await api.exec("ALTER TABLE musics RENAME TO gone");
  try {
    const response = await server.fetch("/api/v1/musics?name=taro");
    assert.deepEqual([response.status, await response.json()], [500, { error: "Internal Server Error" }]);
    const [row, ...others] = await waitForErrors();
    assert.deepEqual(others, []);
    const { first_seen: _first, last_seen: _last, ...known } = row;
    assert.deepEqual(known, {
      app: "api",
      error_class: "Error",
      file: "src/shop.ts",
      method: "musicsForSale",
      line: lineOf("src/shop.ts", "FROM musics m WHERE m.is_default = 0"),
      route: "GET /api/v1/musics",
      detail: null,
      commit_sha: commit,
      count: 1,
    });
  } finally {
    await api.exec("ALTER TABLE gone RENAME TO musics");
  }
});

test("an error before the route is reached has the route, with no id in it", async () => {
  await api.exec("ALTER TABLE sessions RENAME TO gone");
  try {
    const response = await server.fetch("/api/v1/user/music/42", { method: "POST", headers: { authorization: "Bearer a" } });
    assert.equal(response.status, 500);
    const [row] = await waitForErrors();
    assert.equal(row.file, "src/session.ts");
    assert.equal(row.method, "authenticate");
    assert.equal(row.line, lineOf("src/session.ts", "SELECT user_id FROM sessions"));
    assert.equal(row.route, "POST /api/v1/user/music/:id");
  } finally {
    await api.exec("ALTER TABLE gone RENAME TO sessions");
  }
});

test("an error at an address that does not exist is saved without a route", async () => {
  await api.exec("ALTER TABLE sessions RENAME TO gone");
  try {
    assert.equal((await server.fetch("/api/v1/user/taro", { headers: { authorization: "Bearer a" } })).status, 500);
    const [row] = await waitForErrors();
    assert.deepEqual([row.file, row.route], ["src/session.ts", null]);
  } finally {
    await api.exec("ALTER TABLE gone RENAME TO sessions");
  }
});

test("an error of a screen is saved apart, and one with a message in it is not saved", async () => {
  await api.exec("INSERT INTO users (id, name, email, provider, uid) VALUES (1, 'taro', 'taro@example.com', 'google', 'g-1')");
  await api
    .prepare("INSERT INTO sessions (token_hash, user_id, expires_at) VALUES (?, 1, '2999-01-01T00:00:00.000Z')")
    .bind(createHash("sha256").update("word").digest("hex"))
    .run();
  const error = { error_class: "TypeError", detail: null, screen: "/", places: [["index-T3jBJgtO.js", 1, 2]], commit };
  const post = (body) =>
    server.fetch("/api/v1/user/errors", {
      method: "POST",
      headers: { cookie: "token=word", "sec-fetch-site": "same-origin" },
      body: JSON.stringify(body),
    });
  assert.equal((await post({ ...error, message: "taro" })).status, 204);
  assert.equal((await post(error)).status, 204);
  const [row, ...others] = await waitForErrors("screen_errors");
  assert.deepEqual(others, []);
  assert.deepEqual([row.error_class, row.places, row.count], ["TypeError", '[["index-T3jBJgtO.js",1,2]]', 1]);
  assert.deepEqual(await saved(), []);
});

test("the code of a library is not taken for ours", () => {
  const built = read("dist/index.js");
  const { places } = JSON.parse(JSON.parse(built.match(/BUILD = (".*");/)[1]));
  const lines = built.split("\n");
  let file = "";
  const wrong = lines.flatMap((text, i) => {
    file = text.match(/^\/\/ (\S+\.[jt]s)$/)?.[1] ?? file;
    const ours = places.findLast(([line]) => line <= i + 1)?.length === 4;
    return ours && file.startsWith("node_modules/") && text.trim() && !text.startsWith("//") ? [`${i + 1}: ${text}`] : [];
  });
  assert.deepEqual(wrong, []);
});

test("the API answers as usual when the error cannot be saved", async () => {
  await api.exec("ALTER TABLE musics RENAME TO gone");
  await errors.exec("ALTER TABLE errors RENAME TO gone");
  try {
    server.clearLogs();
    assert.equal((await server.fetch("/api/v1/musics")).status, 500);
    for (let i = 0; i < 50 && !JSON.stringify(server.getLogs()).includes("エラーを送れなかった"); i++) await new Promise((resolve) => setTimeout(resolve, 100));
    assert.match(JSON.stringify(server.getLogs()), /エラーを送れなかった/);
  } finally {
    await api.exec("ALTER TABLE gone RENAME TO musics");
    await errors.exec("ALTER TABLE gone RENAME TO errors");
  }
});
