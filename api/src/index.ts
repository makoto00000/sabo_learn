import { Hono } from "hono";
import { login } from "./login";
import { authenticate, type Variables } from "./session";
import { currentUser } from "./user";

const app = new Hono<{ Bindings: Env; Variables: Variables }>();

app.post("/auth/google/callback", login);
app.get("/api/v1/user", authenticate, currentUser);

app.notFound((c) => c.json({ error: "Not Found" }, 404));
// The answer does not say what happened: the message can have a user's data in it.
app.onError((error, c) => {
  console.error(error);
  return c.json({ error: "Internal Server Error" }, 500);
});

export default app;
