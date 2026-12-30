import { Hono } from "hono";
import { bodyLimit } from "hono/body-limit";
import { addCoin } from "./coin";
import { login } from "./login";
import { savePlaylist } from "./playlist";
import { report, reportScreen } from "./report";
import { setMultiWallpaper, setSoloWallpaper } from "./room";
import { authenticate, fromOurPage, logOut, type Variables } from "./session";
import { buyMusic, buyWallpaper, musicsForSale, wallpapersForSale } from "./shop";
import { currentUser, finishGuide } from "./user";

const app = new Hono<{ Bindings: Env; Variables: Variables }>();

app.post("/api/v1/session", login);
app.delete("/api/v1/session", fromOurPage, logOut);
app.get("/api/v1/musics", musicsForSale);
app.get("/api/v1/wallpapers", wallpapersForSale);

// Everything below is about the person who logged in. The pattern matches /api/v1/user too.
app.use("/api/v1/user/*", authenticate);
app.get("/api/v1/user", currentUser);
app.put("/api/v1/user/isNewUser", finishGuide);
app.put("/api/v1/user/coin", addCoin);
app.put("/api/v1/user/playlist", savePlaylist);
app.post("/api/v1/user/music/:id", buyMusic);
app.post("/api/v1/user/wallpaper/:id", buyWallpaper);
app.put("/api/v1/user/wallpaper/solo", setSoloWallpaper);
app.put("/api/v1/user/wallpaper/multi", setMultiWallpaper);
app.post("/api/v1/user/errors", bodyLimit({ maxSize: 4096, onError: (c) => c.body(null, 413) }), reportScreen);

app.notFound((c) => c.json({ error: "Not Found" }, 404));
// The answer does not say what happened: the message can have a user's data in it.
app.onError((error, c) => {
  console.error(error);
  report(error, c);
  return c.json({ error: "Internal Server Error" }, 500);
});

export default app;
