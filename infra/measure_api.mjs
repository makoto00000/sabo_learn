// Asks the app that is live how much CPU time its API uses, and whether the free plan (10 ms for a request) stops it.
// The free plan lets requests go over for some minutes and then stops all of them, so this keeps asking for a while.
// Run by .github/workflows/cloudflare_deploy.yml with measure=true. The output is public: it has no address in it.
import { spawn } from "node:child_process";
import { createHash, randomBytes, randomUUID } from "node:crypto";
import { setTimeout as sleep } from "node:timers/promises";

const { CLOUDFLARE_API_TOKEN, CLOUDFLARE_ACCOUNT_ID, ADDRESS, GOOGLE_CLIENT_ID, MINUTES = "10" } = process.env;
const API = process.env.CLOUDFLARE_API_BASE_URL ?? "https://api.cloudflare.com/client/v4";
const GOOGLE_KEYS = "https://www.googleapis.com/oauth2/v3/certs";
const LIMIT = 10;
const WORKER = "sabo-learn-api";
const address = `${ADDRESS.includes("://") ? "" : "https://"}${ADDRESS}`.replace(/\/$/, "");

async function cloudflare(path, body) {
  const response = await fetch(`${API}/accounts/${CLOUDFLARE_ACCOUNT_ID}${path}`, {
    method: body ? "POST" : "GET",
    headers: { authorization: `Bearer ${CLOUDFLARE_API_TOKEN}`, "content-type": "application/json" },
    body: body && JSON.stringify(body),
  });
  const answer = await response.json();
  if (!answer.success) throw new Error(`Cloudflare: ${response.status} ${JSON.stringify(answer.errors)}`);
  return answer.result;
}

const { uuid } = (await cloudflare("/d1/database?name=sabo-learn")).find((database) => database.name === "sabo-learn");
const sql = (text, ...params) => cloudflare(`/d1/database/${uuid}/query`, { sql: text, params });

// A user with what every new user has, and a session for them
const uid = `measure-${randomUUID()}`;
const token = randomBytes(32).toString("hex");
const user = "(SELECT id FROM users WHERE uid = ?1)";
async function addUser() {
  await sql("INSERT INTO users (provider, uid, name, email, solo_wallpaper_id, multi_wallpaper_id) VALUES ('measure', ?1, 'measure', ?1 || '@example.com', 1, 2)", uid);
  await sql(`INSERT INTO wallpaper_purchases (user_id, wallpaper_id) SELECT ${user}, id FROM wallpapers WHERE id <= 2`, uid);
  await sql(`INSERT INTO music_purchases (user_id, music_id) SELECT ${user}, id FROM musics WHERE id <= 3`, uid);
  await sql(`INSERT INTO playlists (user_id, music_order) VALUES (${user}, '[1, 2, 3]')`, uid);
  await sql(`INSERT INTO playlist_musics (playlist_id, music_id) SELECT (SELECT id FROM playlists WHERE user_id = ${user}), id FROM musics WHERE id <= 3`, uid);
  await sql(`INSERT INTO sessions (token_hash, user_id, expires_at) VALUES (?2, ${user}, ?3)`, uid,
    createHash("sha256").update(token).digest("hex"), new Date(Date.now() + 3_600_000).toISOString());
}

// Looks like one of Google's, but the signature is random. Checking the signature is the heavy part of a login.
async function fakeIdToken() {
  const { keys } = await (await fetch(process.env.GOOGLE_KEYS_URL ?? GOOGLE_KEYS)).json();
  const encode = (part) => Buffer.from(JSON.stringify(part)).toString("base64url");
  const claims = { iss: "https://accounts.google.com", aud: GOOGLE_CLIENT_ID, sub: "1", exp: Math.floor(Date.now() / 1000) + 3600 };
  return `${encode({ alg: "RS256", kid: keys[0].kid })}.${encode(claims)}.${randomBytes(256).toString("base64url")}`;
}

const events = [];
function watch() {
  const tail = spawn("npx", ["wrangler", "tail", WORKER, "--format", "json"], { cwd: new URL("../api", import.meta.url), stdio: ["ignore", "pipe", "inherit"], detached: true });
  let text = "";
  tail.stdout.setEncoding("utf8").on("data", (chunk) => {
    text += chunk;
    for (let end; (end = text.indexOf("\n}\n")) >= 0; text = text.slice(end + 3)) {
      try {
        events.push(JSON.parse(text.slice(text.indexOf("{"), end + 2)));
      } catch {
        // Not an event
      }
    }
  });
  return tail;
}

const at = (sorted, part) => sorted[Math.min(sorted.length - 1, Math.floor(sorted.length * part))];

function report(name, path, statuses) {
  const seen = events.filter((event) => new URL(event.event?.request?.url ?? "http://none/").pathname === path);
  const times = seen.map((event) => event.cpuTime).filter(Number.isFinite).sort((a, b) => a - b);
  const counts = Object.entries(Object.groupBy(statuses, String)).map(([status, all]) => `${status}が${all.length}回`).join("、");
  const stopped = seen.filter((event) => event.outcome === "exceededCpu").length;
  const cpu = times.length ? `中央値${at(times, 0.5)}、90%が${at(times, 0.9)}以下、最大${times.at(-1)}` : "分からない";
  return `| ${name} | ${counts} | ${times.length} | ${cpu} | ${times.filter((t) => t > LIMIT).length} | ${stopped} |`;
}

const send = (path, init) => fetch(`${address}${path}`, { ...init, signal: AbortSignal.timeout(20_000) }).then((r) => r.status, () => "応答なし");

const statuses = { user: [], login: [], screen: [] };
const tail = watch();
try {
  await addUser();
  // The form that Google sends (api/src/login.ts)
  const body = GOOGLE_CLIENT_ID && new URLSearchParams({ credential: await fakeIdToken(), g_csrf_token: "measure" });
  await sleep(10_000);
  for (const end = Date.now() + Number(MINUTES) * 60_000; Date.now() < end; await sleep(1000)) {
    statuses.user.push(await send("/api/v1/user", { headers: { authorization: `Bearer ${token}` } }));
    if (body) statuses.login.push(await send("/api/v1/session", { method: "POST", body, headers: { cookie: "g_csrf_token=measure" }, redirect: "manual" }));
    statuses.screen.push(await send("/soloroom"));
  }
  await sleep(10_000);
} finally {
  await sql("DELETE FROM users WHERE uid = ?1", uid);
  // npx starts more processes. Stopping only npx could leave them, and then this would never end.
  if (tail.exitCode === null) process.kill(-tail.pid);
}

console.log(`${MINUTES}分間、1秒おきに呼んだ結果。無料プランの上限は1回${LIMIT}ミリ秒。\n`);
console.log("| 呼んだもの | 応答 | 測れた回数 | CPU時間（ミリ秒） | 上限を超えた回数 | 途中で止められた回数 |\n|---|---|---|---|---|---|");
console.log(report("自分の情報（200なら成功）", "/api/v1/user", statuses.user));
if (statuses.login.length) console.log(report("ログインの確認（偽の署名なので、303でログイン画面に戻れば成功）", "/api/v1/session", statuses.login));
else console.log("\n変数 GOOGLE_CLIENT_ID がないので、ログインは測っていない。");
const onScreen = events.filter((event) => new URL(event.event?.request?.url ?? "http://none/").pathname === "/soloroom").length;
console.log(`\n画面は${statuses.screen.length}回開き、そのうちWorkerが動いたのは${onScreen}回。0回なら、画面はCPU時間を使っていない。`);
if (!events.some((event) => Number.isFinite(event.cpuTime))) {
  console.log("\nCPU時間が記録に入っていなかった。Cloudflareの画面（Workers & Pages > sabo-learn-api > Metrics）で見る。");
  process.exitCode = 1;
}
if (statuses.user.some((s) => s !== 200) || statuses.login.some((s) => s !== 303) || statuses.screen.some((s) => s !== 200) || onScreen) process.exitCode = 1;
