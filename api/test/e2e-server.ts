import { exportJWK, generateKeyPair, SignJWT } from "jose";
import app from "../src/index";
import { register } from "../src/login";
import { startSession } from "../src/session";

// The API for the browser tests (frontend/app/e2e). A test cannot log in with Google, so it asks here for a new user.
// This is not deployed: what is deployed starts from src/index.ts (wrangler.jsonc).
app.post("/e2e/users", async (c) => {
  const { name, coin } = await c.req.json<{ name: string; coin: number }>();
  const user = (await register(c.env.DB, `e2e-${name}`, name, `${name}@example.com`))!;
  await c.env.DB.prepare("UPDATE users SET coin = ? WHERE id = ?").bind(coin, user.id).run();
  return c.json({ token: await startSession(c.env.DB, user.id) }, 201);
});

// Stands in for Google: an ID token signed with a key of our own, which the API below takes for the key of Google.
let google: ReturnType<typeof generateKeyPair> | undefined;
const keys = () => (google ??= generateKeyPair("RS256", { extractable: true }));

app.post("/e2e/google", async (c) => {
  const claims = { ...(await c.req.json<Record<string, unknown>>()), email_verified: true };
  const token = new SignJWT(claims)
    .setProtectedHeader({ alg: "RS256", kid: "e2e" })
    .setIssuer("https://accounts.google.com")
    .setAudience(c.env.GOOGLE_CLIENT_ID)
    .setExpirationTime("1h");
  return c.json({ token: await token.sign((await keys()).privateKey) }, 201);
});

const realFetch = globalThis.fetch;
globalThis.fetch = async (input, init) => {
  if (String(input) !== "https://www.googleapis.com/oauth2/v3/certs") return realFetch(input, init);
  return Response.json({ keys: [{ ...(await exportJWK((await keys()).publicKey)), kid: "e2e", alg: "RS256" }] });
};

export default app;
