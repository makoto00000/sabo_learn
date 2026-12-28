import type { Music, User, Wallpaper } from "@/app/types/User";
import { router } from "./router";

// The same functions as utils/Actions.ts, which run on the server of Next.js.
async function change<T>(method: "POST" | "PUT", path: string, body?: unknown): Promise<T | undefined> {
  const res = await fetch(`/api/v1/user/${path}`, {
    method,
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
  return res.status === 200 ? await res.json() : undefined;
}

export async function addCoinAction(time: number, coin: number) {
  const data = await change<{ prevCoin: number }>("PUT", "coin", { coin });
  if (data) router.history.push(`/?time=${time}&coin=${coin}&prevCoin=${data.prevCoin}`);
}

export const registerPlaylist = (musicIds: number[]) => change<Music>("PUT", "playlist", { musicIds });
export const registerWallpaper = (roomType: "solo" | "multi", wallpaperId: number) =>
  change<Wallpaper>("PUT", `wallpaper/${roomType}`, { wallpaperId });
export const buyMusic = (musicId: number) => change<Music>("POST", `music/${musicId}`);
export const buyWallpaper = (wallpaperId: number) => change<Wallpaper>("POST", `wallpaper/${wallpaperId}`);
export const changeFalseIsNewUser = () => change<User>("PUT", "isNewUser");
