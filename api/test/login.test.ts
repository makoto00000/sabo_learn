import { env } from "cloudflare:workers";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import app from "../src/index";
import { idToken, publicKey, serveGoogleKeys, stranger } from "./google";

const person = { sub: "g-1", name: "taro", email: "taro@example.com" };
const login = (id_token: unknown, bindings: Partial<Env> = {}) =>
  app.request("/auth/google/callback", { method: "POST", body: JSON.stringify({ id_token }) }, { ...env, ...bindings });
const me = (token: string) => app.request("/api/v1/user", { headers: { authorization: `Bearer ${token}` } }, env);
const tokenOf = async (response: Response) => (await response.json<{ user: { token: string } }>()).user.token;
const count = async (table: string) => (await env.DB.prepare(`SELECT COUNT(*) AS n FROM ${table}`).first<{ n: number }>())!.n;

beforeEach(async () => {
  await env.DB.exec("DELETE FROM users");
  serveGoogleKeys();
});
afterEach(() => {
  vi.useRealTimers();
});

describe("an ID token that Google did not make for us", () => {
  const signWithPublicKey = async () => {
    const encode = (part: unknown) => btoa(JSON.stringify(part)).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
    const claims = { ...person, iss: "https://accounts.google.com", aud: "our-client-id", exp: 9999999999, email_verified: true };
    const text = `${encode({ alg: "HS256", kid: "google-key" })}.${encode(claims)}`;
    const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(publicKey.n), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
    const signature = String.fromCharCode(...new Uint8Array(await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(text))));
    return `${text}.${btoa(signature).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "")}`;
  };

  it.each<[string, () => unknown]>([
    ["nothing", () => undefined],
    ["empty", () => ""],
    ["not a token", () => "a.b.c"],
    ["an object", () => ({ a: 1 })],
    ["another key", () => idToken(person, stranger.privateKey)],
    ["a key Google does not have", () => idToken(person, stranger.privateKey, { kid: "unknown" })],
    ["another algorithm", signWithPublicKey],
    ["another app", () => idToken({ ...person, aud: "other" })],
    ["no app", () => idToken({ ...person, aud: undefined })],
    ["another issuer", () => idToken({ ...person, iss: "https://example.com" })],
    ["expired", () => idToken({ ...person, exp: Math.floor(Date.now() / 1000) - 60 })],
    ["no expiry", () => idToken({ ...person, exp: undefined })],
    ["no person", () => idToken({ ...person, sub: undefined })],
    ["an empty person", () => idToken({ ...person, sub: "" })],
    ["an unconfirmed address", () => idToken({ ...person, email_verified: false })],
    ["an address confirmed only in words", () => idToken({ ...person, email_verified: "true" })],
  ])("is refused: %s", async (_, make) => {
    const response = await login(await make());
    expect(response.status).toBe(401);
    expect(await response.json()).toEqual({ error: "ログインに失敗しました" });
    expect(await count("users")).toBe(0);
  });

  it("refuses everything when the id of our app is not set", async () => {
    expect((await login(await idToken({ ...person, aud: "" }), { GOOGLE_CLIENT_ID: "" })).status).toBe(401);
    expect((await login(await idToken(person), { GOOGLE_CLIENT_ID: "" })).status).toBe(401);
  });

  it("refuses a body that is not JSON", async () => {
    expect((await app.request("/auth/google/callback", { method: "POST", body: "id_token=a" }, env)).status).toBe(401);
    expect((await app.request("/auth/google/callback", { method: "POST", body: "null" }, env)).status).toBe(401);
  });
});

describe("the session", () => {
  it("lets the person who logged in see themselves", async () => {
    const taro = await tokenOf(await login(await idToken(person)));
    const jiro = await tokenOf(await login(await idToken({ sub: "g-2", name: "jiro", email: "jiro@example.com" })));
    expect(await (await me(taro)).json()).toMatchObject({ user: { name: "taro" } });
    expect(await (await me(jiro)).json()).toMatchObject({ user: { name: "jiro" } });
  });

  it("ends 24 hours after the login", async () => {
    vi.useFakeTimers({ now: Date.now(), toFake: ["Date"] });
    const token = await tokenOf(await login(await idToken(person)));
    vi.setSystemTime(Date.now() + 24 * 60 * 60 * 1000 - 1000);
    expect((await me(token)).status).toBe(200);
    vi.setSystemTime(Date.now() + 1000);
    expect((await me(token)).status).toBe(401);
  });

  it("is saved so that the database alone is not enough to log in", async () => {
    const token = await tokenOf(await login(await idToken(person)));
    const saved = await env.DB.prepare("SELECT * FROM sessions").first<{ token_hash: string }>();
    expect(JSON.stringify(saved)).not.toContain(token);
    expect((await me(saved!.token_hash)).status).toBe(401);
  });

  it("removes the person's ended sessions at the next login and keeps the others", async () => {
    await login(await idToken(person));
    await env.DB.exec("UPDATE sessions SET expires_at = '2026-01-01T00:00:00.000Z'");
    const phone = await tokenOf(await login(await idToken(person)));
    await login(await idToken(person));
    expect(await count("sessions")).toBe(2);
    expect((await me(phone)).status).toBe(200);
  });
});

describe("when something fails", () => {
  it("says it cannot log in now when Google's keys cannot be read", async () => {
    vi.resetModules();
    serveGoogleKeys(() => new Response("down", { status: 500 }));
    const fresh = (await import("../src/index")).default;
    const response = await fresh.request("/auth/google/callback", { method: "POST", body: JSON.stringify({ id_token: await idToken(person) }) }, env);
    expect(response.status).toBe(503);
    expect(await response.json()).toEqual({ error: "ログインに失敗しました" });
  });

  it("does not show what went wrong inside", async () => {
    const log = vi.spyOn(console, "error").mockImplementation(() => {});
    const token = await tokenOf(await login(await idToken(person)));
    await env.DB.exec("UPDATE playlists SET music_order = 'secret'");
    const response = await me(token);
    expect(response.status).toBe(500);
    expect(await response.json()).toEqual({ error: "Internal Server Error" });
    expect(log).toHaveBeenCalled();
  });

  it("answers 404 for what does not exist", async () => {
    expect((await app.request("/api/v1/login", { method: "POST" }, env)).status).toBe(404);
    expect((await app.request("/e2e/users", { method: "POST", body: '{"name":"a","coin":1}' }, env)).status).toBe(404);
  });
});

it("gives a new user what the real shop has as default", async () => {
  await login(await idToken(person));
  expect(await env.DB.prepare("SELECT music_order FROM playlists").first()).toEqual({ music_order: "[1, 2, 3]" });
});
