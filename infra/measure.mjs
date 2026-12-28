// Asks the API and the screens that are live how much CPU time they use, and whether the free plan (10 ms for a request) stops it.
// The free plan lets requests go over for some minutes and then stops all of them, so this keeps asking for a while.
// Run by .github/workflows/cloudflare_deploy.yml with measure=true. The output is public: it has no address in it.
import { spawn } from "node:child_process";
import { createHash, randomBytes, randomUUID } from "node:crypto";
import { setTimeout as sleep } from "node:timers/promises";

const { CLOUDFLARE_API_TOKEN, CLOUDFLARE_ACCOUNT_ID, API_ADDRESS, FRONT_ADDRESS, GOOGLE_CLIENT_ID, MINUTES = "10" } = process.env;
const API = process.env.CLOUDFLARE_API_BASE_URL ?? "https://api.cloudflare.com/client/v4";
const GOOGLE_KEYS = "https://www.googleapis.com/oauth2/v3/certs";
const LIMIT = 10;
const WORKERS = { api: "sabo-learn-api", front: "sabo-learn-front" };
const withScheme = (address) => `${address.includes("://") ? "" : "https://"}${address}`.replace(/\/$/, "");
const addresses = { api: withScheme(API_ADDRESS), front: withScheme(FRONT_ADDRESS) };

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

const events = { api: [], front: [] };
function watch(worker) {
  const tail = spawn("npx", ["wrangler", "tail", WORKERS[worker], "--format", "json"], { cwd: new URL("../api", import.meta.url), stdio: ["ignore", "pipe", "inherit"], detached: true });
  let text = "";
  tail.stdout.setEncoding("utf8").on("data", (chunk) => {
    text += chunk;
    for (let end; (end = text.indexOf("\n}\n")) >= 0; text = text.slice(end + 3)) {
      try {
        events[worker].push(JSON.parse(text.slice(text.indexOf("{"), end + 2)));
      } catch {
        // Not an event
      }
    }
  });
  return tail;
}

const at = (sorted, part) => sorted[Math.min(sorted.length - 1, Math.floor(sorted.length * part))];

function report({ name, worker, path, statuses }) {
  const pathname = path.split("?")[0];
  const seen = events[worker].filter((event) => new URL(event.event?.request?.url ?? "http://none/").pathname === pathname);
  const times = seen.map((event) => event.cpuTime).filter(Number.isFinite).sort((a, b) => a - b);
  const counts = Object.entries(Object.groupBy(statuses, String)).map(([status, all]) => `${status}が${all.length}回`).join("、");
  const stopped = seen.filter((event) => event.outcome === "exceededCpu").length;
  const cpu = times.length ? `中央値${at(times, 0.5)}、90%が${at(times, 0.9)}以下、最大${times.at(-1)}` : "分からない";
  return `| ${name} | ${counts} | ${times.length} | ${cpu} | ${times.filter((t) => t > LIMIT).length} | ${stopped} |`;
}

// A screen sends a user it does not know to another page, so a redirect is an answer of its own here.
async function send({ worker, path, init }) {
  try {
    const response = await fetch(`${addresses[worker]}${path}`, { redirect: "manual", ...init, signal: AbortSignal.timeout(20_000) });
    await response.arrayBuffer();
    return response.status;
  } catch {
    return "応答なし";
  }
}

const cookie = { headers: { cookie: `token=${token}` } };
const calls = [
  { name: "API: 自分の情報", worker: "api", path: "/api/v1/user", ok: 200, init: { headers: { authorization: `Bearer ${token}` } } },
  { name: "画面: LP", worker: "front", path: "/lp", ok: 200 },
  { name: "画面: ホーム", worker: "front", path: "/", ok: 200, init: cookie },
  { name: "画面: 部屋（1人）", worker: "front", path: "/soloroom", ok: 200, init: cookie },
  { name: "画面: 画像の変換", worker: "front", path: "/_next/image?url=%2Flogo.png&w=256&q=75", ok: 200 },
];
const tails = Object.keys(WORKERS).map(watch);
try {
  await addUser();
  if (GOOGLE_CLIENT_ID) {
    const init = { method: "POST", body: JSON.stringify({ id_token: await fakeIdToken() }) };
    calls.push({ name: "API: ログインの確認（偽の署名なので、401が正しい）", worker: "api", path: "/auth/google/callback", ok: 401, init });
  }
  for (const call of calls) call.statuses = [];
  await sleep(10_000);
  for (const end = Date.now() + Number(MINUTES) * 60_000; Date.now() < end; await sleep(1000)) {
    for (const call of calls) call.statuses.push(await send(call));
  }
  await sleep(10_000);
} finally {
  await sql("DELETE FROM users WHERE uid = ?1", uid);
  // npx starts more processes. Stopping only npx could leave them, and then this would never end.
  for (const tail of tails) if (tail.exitCode === null) process.kill(-tail.pid);
}

console.log(`${MINUTES}分間、順に呼び、1秒休むのをくり返した結果。無料プランの上限は1回${LIMIT}ミリ秒。\n`);
console.log("| 呼んだもの | 応答 | 測れた回数 | CPU時間（ミリ秒） | 上限を超えた回数 | 途中で止められた回数 |\n|---|---|---|---|---|---|");
for (const call of calls) console.log(report(call));
if (!GOOGLE_CLIENT_ID) console.log("\n変数 GOOGLE_CLIENT_ID がないので、ログインは測っていない。");
for (const [worker, seen] of Object.entries(events)) {
  if (seen.some((event) => Number.isFinite(event.cpuTime))) continue;
  console.log(`\nCPU時間が記録に入っていなかった。Cloudflareの画面（Workers & Pages > ${WORKERS[worker]} > Metrics）で見る。`);
  process.exitCode = 1;
}
if (calls.some(({ statuses, ok }) => statuses.some((status) => status !== ok))) process.exitCode = 1;
