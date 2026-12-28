import type { Music, User, Wallpaper } from "@/app/types/User";

// The browser adds the cookie of the login by itself, and the page cannot read it.
async function get<T>(path: string): Promise<T | null> {
  try {
    const res = await fetch(`/api/v1/${path}`, { cache: "no-store" });
    return res.ok ? await res.json() : null;
  } catch (error) {
    console.error(error);
    return null;
  }
}

export const getCurrentUser = async () => (await get<{ user: User }>("user"))?.user ?? null;
export const getWallpapers = async () => (await get<{ wallpapers: Wallpaper[] }>("wallpapers"))?.wallpapers ?? null;
export const getMusics = async () => (await get<{ musics: Music[] }>("musics"))?.musics ?? null;
