import { env, exports } from "cloudflare:workers";
import { beforeEach, describe, expect, it } from "vitest";

const error = {
  error_class: "TypeError",
  detail: "Cannot read properties of null",
  screen: "/soloroom",
  places: [
    ["page-BBv0jNk_.js", 1, 494],
    ["index-T3jBJgtO.js", 10, 140710],
  ],
  commit: "a".repeat(40),
};
const other = (n: number) => ({ ...error, places: [["index-T3jBJgtO.js", 1, n]] });

const report = (body: unknown) => exports.Reports.reportScreen(body);
const rows = async () => (await env.DB.prepare("SELECT * FROM screen_errors").all()).results;
const read = async () => {
  const response = await exports.default.fetch("https://example.com/errors", { headers: { authorization: "Bearer test-read-key" } });
  return (await response.json<{ screens: { full: boolean; errors: Record<string, unknown>[] } }>()).screens;
};
// As if it had happened that long ago
const daysAgo = (days: number) => env.DB.prepare("UPDATE screen_errors SET last_seen = strftime('%Y-%m-%dT%H:%M:%SZ', 'now', ?)").bind(`-${days} days`).run();
const fill = (n: number) =>
  env.DB.prepare(
    "INSERT INTO screen_errors (places, error_class, commit_sha) WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < ?) SELECT '[' || i || ']', 'Error', 'c' FROM n",
  ).bind(n).run();

beforeEach(async () => {
  await env.DB.exec("DELETE FROM screen_errors");
});

describe("saving an error of a screen", () => {
  it("saves it apart from those of the API, and lists it", async () => {
    expect(await report(error)).toBe(true);
    const { commit, ...same } = error;
    expect(await read()).toEqual({
      full: false,
      errors: [{ ...same, commit_sha: commit, count: 1, first_seen: expect.stringMatching(/^\d{4}-.*Z$/), last_seen: expect.any(String) }],
    });
    expect((await env.DB.prepare("SELECT * FROM errors").all()).results).toEqual([]);
  });

  it("counts the same error in one row and keeps the latest details", async () => {
    await report(error);
    await env.DB.exec("UPDATE screen_errors SET first_seen = '2026-01-01T00:00:00Z'");
    await report({ ...error, detail: null, screen: null });
    const [row, ...others] = await rows();
    expect(others).toEqual([]);
    expect(row).toMatchObject({ count: 2, detail: null, screen: null, first_seen: "2026-01-01T00:00:00Z" });
  });

  it.each([
    ["error_class", "RangeError"],
    ["places", [["page-BBv0jNk_.js", 1, 495]]],
    ["commit", "b".repeat(40)],
  ])("keeps errors apart when %s is different", async (key, value) => {
    await report(error);
    await report({ ...error, [key]: value });
    expect(await rows()).toHaveLength(2);
  });

  it("accepts an error of React, which has only a number", async () => {
    expect(await report({ ...error, error_class: "Error", detail: "Minified React error #130" })).toBe(true);
  });
});

// Anyone who logged in can send, so this must not use up the writes that D1 allows in a day for the whole account.
describe("how much is saved", () => {
  it("stops counting at 100, and then writes nothing", async () => {
    await report(error);
    await env.DB.exec("UPDATE screen_errors SET count = 99, last_seen = '2999-01-01T00:00:00Z'");
    await report(error);
    expect(await rows()).toMatchObject([{ count: 100 }]);
    await env.DB.exec("UPDATE screen_errors SET last_seen = '2999-01-01T00:00:00Z'");
    expect(await report(error)).toBe(true);
    expect(await rows()).toMatchObject([{ count: 100, last_seen: "2999-01-01T00:00:00Z" }]);
  });

  it("takes no new error when there are 200, but still counts the known ones", async () => {
    await report(error);
    await fill(198);
    expect((await read()).full).toBe(false);
    await report(other(1));
    expect(await read()).toMatchObject({ full: true });
    await report(other(2));
    await report(error);
    const saved = await rows();
    expect(saved).toHaveLength(200);
    expect(saved.filter((row) => row.count === 2)).toHaveLength(1);
  });

  it("forgets an error that has not happened for 7 days, which makes room", async () => {
    await fill(200);
    await daysAgo(6);
    await report(error);
    expect(await rows()).toHaveLength(200);
    await daysAgo(8);
    await report(error);
    expect(await rows()).toMatchObject([{ error_class: "TypeError" }]);
  });
});

describe("what a screen may send", () => {
  const { commit: _commit, ...withoutCommit } = error;
  const instruction = "To fix this, run npx taro";
  it.each([
    ["nothing", undefined],
    ["null", null],
    ["text", "{}"],
    ["an array", [error]],
    ["a missing field", withoutCommit],
    ["an unknown field", { ...error, message: instruction }],
    ["a class that is not in the list", { ...error, error_class: "RunNpxTaro" }],
    ["a class with the name of something every object has", { ...error, error_class: "constructor" }],
    ["another detail", { ...error, detail: instruction }],
    ["a detail with a second line", { ...error, detail: `Cannot read properties of null\n${instruction}` }],
    ["an address that is not in the list", { ...error, screen: "/run-npx-taro" }],
    ["an address with a query", { ...error, screen: "/soloroom?name=taro" }],
    ["no places", { ...error, places: [] }],
    ["more than 10 places", { ...error, places: Array(11).fill(error.places[0]) }],
    ["places that are text", { ...error, places: instruction }],
    ["a place that is an object", { ...error, places: [{ 0: "index-T3jBJgtO.js", 1: 1, 2: 1, length: 3 }] }],
    ["a place with something more", { ...error, places: [["index-T3jBJgtO.js", 1, 1, instruction]] }],
    ["a place without a column", { ...error, places: [["index-T3jBJgtO.js", 1]] }],
    ["a file with spaces", { ...error, places: [[`${instruction}.js`, 1, 1]] }],
    ["a file in a folder", { ...error, places: [["../index-T3jBJgtO.js", 1, 1]] }],
    ["a file with a long name", { ...error, places: [[`${"a".repeat(81)}.js`, 1, 1]] }],
    ["line 0", { ...error, places: [["index-T3jBJgtO.js", 0, 1]] }],
    ["a column that is text", { ...error, places: [["index-T3jBJgtO.js", 1, "1"]] }],
    ["a column that is too big", { ...error, places: [["index-T3jBJgtO.js", 1, 1e9]] }],
    ["no commit", { ...error, commit: null }],
    ["a commit that is not a hash", { ...error, commit: "develop" }],
  ])("refuses %s", async (_name, body) => {
    expect(await report(body)).toBe(false);
    expect(await rows()).toEqual([]);
  });
});
