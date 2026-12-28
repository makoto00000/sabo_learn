import { env } from "cloudflare:workers";
import { beforeEach, describe, expect, it } from "vitest";
import app from "../src/index";
import { startSession } from "../src/session";
import { idToken, serveGoogleKeys } from "./google";

// How the browser logs in and out, and what it may do with its cookie
const HOME = "https://sabo.example";
const OURS = { "sec-fetch-site": "same-origin", origin: HOME };
const person = { sub: "g-1", name: "taro", email: "taro@example.com" };

const send = (method: string, path: string, { headers = OURS as Record<string, string>, token = "", body = undefined as unknown } = {}) =>
  app.request(`${HOME}${path}`, { method, headers: { ...headers, ...(token && { cookie: `token=${token}` }) }, body: body === undefined ? undefined : JSON.stringify(body) }, env);
const login = async (claims: Record<string, unknown> = person, headers?: Record<string, string>) =>
  send("POST", "/api/v1/session", { headers, body: { id_token: await idToken(claims) } });
const cookieOf = (response: Response) => response.headers.get("set-cookie") ?? "";
const tokenOf = (response: Response) => cookieOf(response).match(/^token=([^;]*)/)![1]!;
const count = async (table: string) => (await env.DB.prepare(`SELECT COUNT(*) AS n FROM ${table}`).first<{ n: number }>())!.n;
const user = () => env.DB.prepare("SELECT * FROM users WHERE id = 1").first<Record<string, unknown>>();

beforeEach(async () => {
  await env.DB.exec("DELETE FROM users");
  serveGoogleKeys();
});

describe("logging in", () => {
  it("gives a cookie that the page cannot read, for 24 hours", async () => {
    const response = await login();
    expect(response.status).toBe(200);
    const [value, ...attributes] = cookieOf(response).split("; ");
    expect(value).toMatch(/^token=[0-9a-f]{64}$/);
    expect(attributes.sort()).toEqual(["HttpOnly", "Max-Age=86400", "Path=/", "SameSite=Lax", "Secure"]);
    expect(await response.text()).not.toContain(tokenOf(response));
  });

  it("lets the person who logged in see themselves", async () => {
    const token = tokenOf(await login());
    const response = await send("GET", "/api/v1/user", { token, headers: {} });
    expect(await response.json()).toMatchObject({ user: { name: "taro" } });
  });

  it("gives nothing to someone Google does not know", async () => {
    const response = await login({ ...person, aud: "other" });
    expect(response.status).toBe(401);
    expect(cookieOf(response)).toBe("");
    expect(await count("sessions")).toBe(0);
  });
});

describe("logging out", () => {
  it("ends this session, not only the cookie, and keeps the others", async () => {
    const [here, phone] = [tokenOf(await login()), tokenOf(await login())];
    const response = await send("DELETE", "/api/v1/session", { token: here });
    expect(response.status).toBe(204);
    expect(cookieOf(response)).toMatch(/^token=; Max-Age=0; Path=\//);
    expect((await send("GET", "/api/v1/user", { token: here })).status).toBe(401);
    expect((await send("GET", "/api/v1/user", { token: phone })).status).toBe(200);
  });

  it("works when the session has already ended", async () => {
    expect((await send("DELETE", "/api/v1/session")).status).toBe(204);
    expect((await send("DELETE", "/api/v1/session", { token: "ended" })).status).toBe(204);
  });
});

// The browser adds the cookie by itself, so another site could send a request as the person who is looking at it.
describe("a request with the cookie", () => {
  let token: string;
  beforeEach(async () => {
    await env.DB.exec("INSERT INTO users (id, provider, uid, name, email, coin, solo_wallpaper_id, multi_wallpaper_id) VALUES (1, 'google', 'g-9', 'hanako', 'hanako@example.com', 5000, 1, 2)");
    token = await startSession(env.DB, 1);
  });

  const CHANGES: [string, string, unknown][] = [
    ["POST", "/api/v1/user/music/5", undefined],
    ["PUT", "/api/v1/user/isNewUser", undefined],
    ["PUT", "/api/v1/user/wallpaper/solo", { wallpaperId: 1 }],
    ["DELETE", "/api/v1/session", undefined],
  ];
  const ELSEWHERE: [string, Record<string, string>][] = [
    ["another site", { "sec-fetch-site": "cross-site", origin: "https://evil.example" }],
    ["a neighbour of our address", { "sec-fetch-site": "same-site", origin: "https://other.example" }],
    ["another site, from an old browser", { origin: "https://evil.example" }],
    ["a page that hides where it is", { origin: "null" }],
    ["who knows where", {}],
  ];

  it.each(CHANGES.flatMap((change) => ELSEWHERE.map(([from, headers]) => [...change, from, headers] as const)))(
    "changes nothing: %s %s %j from %s",
    async (method, path, body, _, headers) => {
      const before = await user();
      const response = await send(method, path, { headers, token, body });
      expect(response.status).toBe(403);
      expect(cookieOf(response)).toBe("");
      expect(await user()).toEqual(before);
      expect(await count("sessions")).toBe(1);
      expect(await count("music_purchases")).toBe(0);
    },
  );

  it.each(ELSEWHERE)("does not log anyone in from %s", async (_, headers) => {
    const response = await login(person, headers);
    expect(response.status).toBe(403);
    expect(cookieOf(response)).toBe("");
    expect(await count("users")).toBe(1);
  });

  it.each<[string, Record<string, string>]>([["a browser", OURS], ["an old browser", { origin: HOME }]])("works from our own page in %s", async (_, headers) => {
    expect((await send("POST", "/api/v1/user/music/5", { headers, token })).status).toBe(200);
  });

  it("does not need to say where it is from when the token is in the header", async () => {
    expect((await send("PUT", "/api/v1/user/isNewUser", { headers: { authorization: `Bearer ${token}` } })).status).toBe(200);
  });
});
