import { isScreenError } from "../../../error-receiver/src/screen_error";
import { describeError, startReports } from "@/reports";
import { router } from "@/router";

const COMMIT = "a".repeat(40);
const at = (place: string) => `${location.origin}/assets/${place}`;
const failed = (stack: string[], error: Error = new TypeError("taro@example.com")) =>
  Object.assign(error, { stack: [`${error.name}: ${error.message}`, ...stack].join("\n") });
const chrome = (...places: string[]) => places.map((place) => `    at f (${at(place)})`);

beforeEach(() => history.replaceState(null, "", "/soloroom?name=taro"));

describe("what is said about an error", () => {
  it("is where it happened, and nothing of the message", () => {
    const error = describeError(failed(chrome("page-BBv0jNk_.js:1:494", "index-T3jBJgtO.js:10:140710")), null, COMMIT);
    expect(error).toEqual({
      error_class: "TypeError",
      detail: null,
      screen: "/soloroom",
      places: [["page-BBv0jNk_.js", 1, 494], ["index-T3jBJgtO.js", 10, 140710]],
      commit: COMMIT,
    });
    expect(isScreenError(error)).toBe(true);
  });

  it("reads the places as Safari and Firefox write them", () => {
    const stack = [`f@${at("page-a.js:1:2")}`, `@${at("page-b.js:3:4")}`, `async*g@${at("page-c.js:5:6")}`, "[native code]"];
    expect(describeError(failed(stack), null, COMMIT)?.places).toEqual([["page-a.js", 1, 2], ["page-b.js", 3, 4], ["page-c.js", 5, 6]]);
  });

  it.each([
    ["Cannot read properties of null (reading 'taro')", "Cannot read properties of null"],
    ["Cannot read properties of undefined (reading 'taro')", "Cannot read properties of undefined"],
    ["null is not an object (evaluating 'taro.name')", "Cannot read properties of null"],
    ["undefined is not an object (evaluating 'taro.name')", "Cannot read properties of undefined"],
    [`can't access property "taro", a is null`, "Cannot read properties of null"],
    ["Minified React error #130; visit https://react.dev/errors/130?args[]=taro", "Minified React error #130"],
    ["taro: Cannot read properties of null (reading 'a')", null],
    ["taro is not a function", null],
  ])("says of %j only %j", (message, detail) => {
    const error = describeError(failed(chrome("page-a.js:1:2"), new TypeError(message)), null, COMMIT);
    expect(error?.detail).toBe(detail);
    expect(isScreenError(error)).toBe(true);
  });

  it.each([
    ["one of the browser", new DOMException("taro", "NotAllowedError"), "NotAllowedError"],
    ["one with a name of our own", Object.assign(new Error("a"), { name: "taro" }), "Error"],
  ])("names the class of %s", (_, error, name) => {
    Object.defineProperty(error, "stack", { value: chrome("page-a.js:1:2").join("\n") });
    const described = describeError(error, null, COMMIT);
    expect(described?.error_class).toBe(name);
    expect(isScreenError(described)).toBe(true);
  });

  it("knows every screen, and says nothing of another address", () => {
    const paths = Object.keys(router.routesByPath);
    expect(paths).toContain("/multiroom");
    for (const path of paths) {
      history.replaceState(null, "", path);
      const error = describeError(failed(chrome("page-a.js:1:2")), null, COMMIT);
      expect(error?.screen).toBe(path);
      expect(isScreenError(error)).toBe(true);
    }
    history.replaceState(null, "", "/taro");
    expect(describeError(failed(chrome("page-a.js:1:2")), null, COMMIT)?.screen).toBeNull();
  });

  // React stops inside itself then, so only the components around it lead to our code.
  it("puts the components first when React itself failed", () => {
    const numbers = Array.from({ length: 10 }, (_, i) => i + 1);
    const error = failed(chrome(...numbers.map((n) => `index-a.js:10:${n}`)), new Error("Minified React error #130; visit"));
    const components = `\n${chrome(...numbers.map((n) => `page-a.js:1:${n}`)).join("\n")}`;
    const described = describeError(error, components, COMMIT);
    expect(described?.places.map(([file]) => file)).toEqual([...Array(5).fill("page-a.js"), ...Array(5).fill("index-a.js")]);
    expect(isScreenError(described)).toBe(true);
  });

  it.each([
    ["it was in an extension", failed(["    at f (chrome-extension://abc/assets/page-a.js:1:2)"])],
    ["it was on another site", failed(["    at f (https://example.com/assets/page-a.js:1:2)"])],
    ["it has no stack", Object.assign(new Error("a"), { stack: undefined })],
    ["it is not an error", "taro"],
    ["there is none", null],
  ])("is nothing when %s", (_, error) => {
    expect(describeError(error, null, COMMIT)).toBeUndefined();
  });
});

describe("sending", () => {
  let stop: () => void;
  let caught: (error: unknown, info: { componentStack?: string }) => void;
  const post = vi.fn(async (_path: string, _init: RequestInit) => new Response(null, { status: 204 }));
  const sent = () => post.mock.calls.map(([, init]) => JSON.parse(init.body as string).places[0][2]);
  const fail = (n: number) => window.dispatchEvent(new ErrorEvent("error", { error: failed(chrome(`page-a.js:1:${n}`)) }));

  beforeEach(() => {
    post.mockClear();
    vi.stubGlobal("fetch", post);
    vi.spyOn(console, "error").mockImplementation(() => {});
    ({ caught, stop } = startReports(COMMIT));
  });
  afterEach(() => {
    stop();
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  it("sends an error that nothing caught", () => {
    fail(1);
    expect(post.mock.calls).toEqual([["/api/v1/user/errors", expect.objectContaining({ method: "POST", keepalive: true })]]);
    expect(sent()).toEqual([1]);
  });

  it("sends a promise that failed, and one that React caught, which stays in the console", () => {
    window.dispatchEvent(Object.assign(new Event("unhandledrejection"), { reason: failed(chrome("page-a.js:1:2")) }));
    const error = failed(chrome("page-a.js:1:3"));
    caught(error, {});
    expect(sent()).toEqual([2, 3]);
    expect(console.error).toHaveBeenCalledWith(error);
  });

  it("sends the same error once, and at most 5", () => {
    for (const n of [1, 1, 2, 3, 4, 5, 6]) fail(n);
    expect(sent()).toEqual([1, 2, 3, 4, 5]);
  });

  // It would be a new error, and be sent again.
  it("does not fail when it cannot send", async () => {
    const unhandled = vi.fn();
    process.on("unhandledRejection", unhandled);
    post.mockRejectedValueOnce(new TypeError("Failed to fetch"));
    fail(1);
    await new Promise((resolve) => setTimeout(resolve, 10));
    process.off("unhandledRejection", unhandled);
    expect(post).toHaveBeenCalledTimes(1);
    expect(unhandled).not.toHaveBeenCalled();
  });

  it("sends nothing from a build that is not deployed", () => {
    stop();
    ({ caught, stop } = startReports(undefined));
    fail(1);
    caught(failed(chrome("page-a.js:1:3")), {});
    expect(post).not.toHaveBeenCalled();
  });
});
