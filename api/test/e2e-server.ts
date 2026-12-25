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

export default app;
