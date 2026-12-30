import { createExecutionContext, env, waitOnExecutionContext } from "cloudflare:test";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { isErrorEvent } from "../../error-receiver/src/event";
import app from "../src/index";
import { type Build, describeError, send } from "../src/report";
import { startSession } from "../src/session";

// Lines 11 to 20 of the built file are lines 1 to 10 of src/shop.ts, and so on. The rest is libraries.
const build: Build = {
  commit: "a".repeat(40),
  files: ["src/shop.ts", "src/items.ts"],
  places: [
    [1, 1],
    [11, 1, 0, 1],
    [12, 1, 0, 2],
    [12, 30, 0, 3],
    [21, 1],
    [31, 1, 1, 7],
    [41, 1],
  ],
};
const failed = (stack: string[], error: Error = new TypeError("taro@example.com")) =>
  Object.assign(error, { stack: `${error.name}: ${error.message}\n${stack.map((line) => `    at ${line}`).join("\n")}` });
const describeStack = (...stack: string[]) => describeError(failed(stack), "GET /api/v1/musics", build);

describe("what is said about an error", () => {
  it("is where it happened in our code, and nothing of the message", () => {
    const event = describeStack("Object.parse (index.js:5:3)", "async musicsForSale (index.js:12:8)", "async index.js:31:2");
    expect(event).toEqual({
      app: "api",
      error_class: "TypeError",
      file: "src/shop.ts",
      line: 2,
      method: "musicsForSale",
      route: "GET /api/v1/musics",
      detail: null,
      commit: "a".repeat(40),
    });
    expect(isErrorEvent(event)).toBe(true);
  });

  it.each([
    ["index.js:12:29", 2],
    ["index.js:12:30", 3],
    ["index.js:15:1", 3],
    ["file:///work/index.js:20:9", 3],
  ])("finds the line of %s", (place, line) => {
    expect(describeStack(`f (${place})`)).toMatchObject({ file: "src/shop.ts", line });
  });

  it.each([
    ["f (index.js:12:1)", "f"],
    ["async f (index.js:12:1)", "f"],
    ["Object.f [as g] (index.js:12:1)", "f"],
    ["new Shop (index.js:12:1)", "Shop"],
    ["index.js:12:1", "<anonymous>"],
    ["async index.js:12:1", "<anonymous>"],
    ["Array.<anonymous> (index.js:12:1)", "<anonymous>"],
    ["taro@example.com (index.js:12:1)", "<anonymous>"],
  ])("names the function of %s", (frame, method) => {
    const event = describeStack(frame);
    expect(event).toMatchObject({ method });
    expect(isErrorEvent(event)).toBe(true);
  });

  it.each([
    ["Cannot read properties of undefined (reading 'taro')", "Cannot read properties of undefined"],
    ["Cannot read properties of null (reading 'taro')", "Cannot read properties of null"],
    ["taro: Cannot read properties of null (reading 'a')", null],
    ["taro is not a function", null],
  ])("says of %j only %j", (message, detail) => {
    expect(describeError(failed(["f (index.js:12:1)"], new TypeError(message)), null, build)).toMatchObject({ detail });
  });

  // A message can have what a user sent in it.
  it("does not take a line of the message for a place", () => {
    const error = new Error("a\n    at taro (index.js:31:1)");
    expect(describeError(failed(["f (index.js:12:1)"], error), null, build)).toMatchObject({ file: "src/shop.ts", method: "f" });
    expect(describeError(failed(["parse (index.js:5:1)"], error), null, build)).toBeUndefined();
  });

  it.each([
    ["it was not in our code", failed(["parse (index.js:5:1)", "<anonymous>", "async Promise.all (index 0)", "f (other.js:12:1)"]), build],
    ["there is no stack", Object.assign(new Error("a"), { stack: undefined }), build],
    ["it does not run as it was built", failed(["f (index.js:12:1)"]), undefined],
  ])("is nothing when %s", (_, error, from) => {
    expect(describeError(error, null, from)).toBeUndefined();
  });
});

describe("reporting", () => {
  const broken = { prepare: () => { throw new TypeError("taro@example.com"); } } as unknown as D1Database;
  const fetchBroken = async (bindings: Partial<Env>, path = "/api/v1/musics") => {
    const context = createExecutionContext();
    const response = await app.fetch(new Request(`https://example.com${path}`, { headers: { authorization: "Bearer a" } }), { ...env, DB: broken, ...bindings }, context);
    await waitOnExecutionContext(context);
    return { status: response.status, body: await response.json() };
  };
  const answer = { status: 500, body: { error: "Internal Server Error" } };
  let log: ReturnType<typeof vi.spyOn>;

  beforeEach(() => {
    log = vi.spyOn(console, "error").mockImplementation(() => {});
  });
  afterEach(() => {
    vi.restoreAllMocks();
  });

  it("does nothing where there is no error-receiver", async () => {
    expect(await fetchBroken({ ERRORS: undefined })).toEqual(answer);
    expect(log).toHaveBeenCalledTimes(1);
  });

  it("sends nothing when it does not run as it was built", async () => {
    const report = vi.fn();
    expect(await fetchBroken({ ERRORS: { report, reportScreen: vi.fn() } })).toEqual(answer);
    expect(report).not.toHaveBeenCalled();
  });

  it.each([
    ["accepted", async () => true, 0],
    ["refused", async () => false, 1],
    ["not reachable", async () => { throw new Error("a"); }, 1],
  ])("goes on when it was %s, and says so in the log when it was not saved", async (_, report, times) => {
    await send(report());
    expect(log).toHaveBeenCalledTimes(times);
  });
});

describe("an error of a screen", () => {
  const error = { error_class: "TypeError" };
  let token: string;
  let log: ReturnType<typeof vi.spyOn>;

  beforeEach(async () => {
    log = vi.spyOn(console, "error").mockImplementation(() => {});
    await env.DB.exec("DELETE FROM users");
    await env.DB.exec("INSERT INTO users (id, name, email, provider, uid) VALUES (1, 'taro', 'taro@example.com', 'google', 'g-1')");
    token = await startSession(env.DB, 1);
  });
  afterEach(() => {
    vi.restoreAllMocks();
  });

  const post = async (reportScreen: unknown, body: BodyInit = JSON.stringify(error), headers: Record<string, string> = {}) => {
    const context = createExecutionContext();
    const request = new Request("https://example.com/api/v1/user/errors", {
      method: "POST",
      headers: { "sec-fetch-site": "same-origin", cookie: `token=${token}`, ...headers },
      body,
    });
    const response = await app.fetch(request, { ...env, ERRORS: reportScreen && { reportScreen } } as Env, context);
    await waitOnExecutionContext(context);
    return response.status;
  };

  it("is handed on as it is, for error-receiver to check", async () => {
    const reportScreen = vi.fn(async () => true);
    expect(await post(reportScreen)).toBe(204);
    expect(reportScreen.mock.calls).toEqual([[error]]);
    expect(log).not.toHaveBeenCalled();
  });

  it("goes nowhere where there is no error-receiver, as in tests and on a developer's machine", async () => {
    expect(await post(undefined)).toBe(204);
  });

  it.each([
    ["nobody is logged in", { cookie: "" }, 401],
    ["another site makes the browser send it", { "sec-fetch-site": "cross-site" }, 403],
  ])("is not taken when %s", async (_, headers, status) => {
    const reportScreen = vi.fn(async () => true);
    expect(await post(reportScreen, undefined, headers)).toBe(status);
    expect(reportScreen).not.toHaveBeenCalled();
  });

  it("is not taken when it is too long", async () => {
    const reportScreen = vi.fn(async () => true);
    expect(await post(reportScreen, JSON.stringify({ error_class: "a".repeat(4096) }))).toBe(413);
    expect(reportScreen).not.toHaveBeenCalled();
    expect(log).not.toHaveBeenCalled();
  });

  // An error here would itself become an error of the API.
  it.each([
    ["it is not JSON", "taro", async () => false],
    ["it was refused", "{}", async () => false],
    ["error-receiver fails", "{}", async () => { throw new Error("a"); }],
  ])("only leaves a line in the log when %s", async (_, body, reportScreen) => {
    expect(await post(reportScreen, body)).toBe(204);
    expect(log.mock.calls).toEqual([["エラーを送れなかった:", expect.anything()]]);
  });
});
