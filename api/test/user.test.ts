import { env } from "cloudflare:workers";
import { beforeEach, describe, expect, it, vi } from "vitest";
import app from "../src/index";
import { startSession } from "../src/session";

// What contract.test.ts cannot compare with Rails
const LONG_AGO = "2026-01-01T00:00:00.000Z";
let token: string;

beforeEach(async () => {
  await env.DB.exec("DELETE FROM users");
  await env.DB.prepare(
    `INSERT INTO users (id, provider, uid, name, email, coin, solo_wallpaper_id, multi_wallpaper_id, updated_at)
       VALUES (1, 'google', 'g-1', 'taro', 'taro@example.com', 5000, 1, 2, ?)`,
  ).bind(LONG_AGO).run();
  token = await startSession(env.DB, 1);
});

const send = (method: string, path: string, body?: string) =>
  app.request(`/api/v1/user${path}`, { method, headers: { authorization: `Bearer ${token}` }, body }, env);
const user = async () => (await env.DB.prepare("SELECT * FROM users").first<Record<string, unknown>>())!;

describe("a request that cannot be read", () => {
  it.each([
    ["/coin", undefined], ["/coin", "coin=1"], ["/coin", "null"], ["/coin", '{"coin":null}'],
    ["/playlist", undefined], ["/playlist", "[1]"], ["/playlist", '{"musicIds":null}'],
    ["/wallpaper/solo", undefined], ["/wallpaper/solo", "{}"], ["/wallpaper/multi", '{"wallpaperId":"a"}'], ["/wallpaper/multi", '{"wallpaperId":{}}'],
  ])("is refused and changes nothing: %s %s", async (path, body) => {
    const before = await user();
    expect((await send("PUT", path, body)).status).toBe(400);
    expect(await user()).toEqual(before);
  });

  it("does not show what went wrong inside when there is no wallpaper", async () => {
    expect(await (await send("PUT", "/wallpaper/solo", "{}")).json()).toEqual({ error: "不正なリクエスト" });
  });
});

it.each([
  ["PUT", "/isNewUser", undefined],
  ["PUT", "/coin", '{"coin":1}'],
  ["PUT", "/wallpaper/solo", '{"wallpaperId":1}'],
  ["POST", "/music/5", undefined],
])("keeps when the user was changed: %s %s", async (method, path, body) => {
  expect((await send(method, path, body)).status).toBe(200);
  expect((await user()).updated_at).not.toBe(LONG_AGO);
});

it.each(['{"coin":0}', '{"coin":0.5}', '{"coin":"a"}'])("answers the coins the user has when none are added: %s", async (body) => {
  const before = await user();
  const response = await send("PUT", "/coin", body);
  expect(response.status).toBe(200);
  expect(await response.json()).toEqual({ coin: 5000, prevCoin: 5000 });
  expect(await user()).toEqual(before);
});

it("takes no coins when the purchase cannot be saved", async () => {
  vi.spyOn(console, "error").mockImplementation(() => {});
  await env.DB.exec("CREATE TRIGGER broken BEFORE INSERT ON music_purchases BEGIN SELECT RAISE(ABORT, 'secret'); END");
  try {
    const response = await send("POST", "/music/5");
    expect(response.status).toBe(500);
    expect(await response.json()).toEqual({ error: "Internal Server Error" });
    expect((await user()).coin).toBe(5000);
  } finally {
    await env.DB.exec("DROP TRIGGER broken");
  }
});
