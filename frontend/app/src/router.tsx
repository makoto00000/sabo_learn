import { createRootRoute, createRoute, createRouter, lazyRouteComponent, redirect } from "@tanstack/react-router";
import { captureException } from "@sentry/react";
import { createRef } from "react";
import { getCurrentUser, getMusics, getWallpapers } from "@/app/utils/api";
import NotFound from "@/app/not-found/page";

async function userOr(elsewhere: "/login" | "/lp") {
  const user = await getCurrentUser();
  if (!user) throw redirect({ to: elsewhere });
  return user;
}

// Only Google Chrome calls itself this.
type Brands = { userAgentData?: { brands: { brand: string }[] } };
const isGoogleChrome = () =>
  !!(navigator as Navigator & Brands).userAgentData?.brands.some(({ brand }) => brand === "Google Chrome");

const root = createRootRoute();
const page = <Path extends string>(path: Path, component: ReturnType<typeof lazyRouteComponent>) =>
  createRoute({ getParentRoute: () => root, path, component });

const home = createRoute({
  getParentRoute: () => root,
  path: "/",
  // What was earned in the room, which ResultModal shows
  validateSearch: ({ time, coin, prevCoin }): { time?: number; coin?: number; prevCoin?: number } =>
    [time, coin, prevCoin].every(Number.isFinite) ? ({ time, coin, prevCoin } as Record<string, number>) : {},
  loader: async () => {
    const [currentUser, wallpapers, musics] = await Promise.all([userOr("/lp"), getWallpapers(), getMusics()]);
    return { currentUser, wallpapers, musics: musics && musics.map((music) => ({ ...music, ref: createRef<HTMLAudioElement>() })) };
  },
  component: lazyRouteComponent(() => import("@/app/page")),
});
const soloRoom = createRoute({
  getParentRoute: () => root,
  path: "/soloroom",
  loader: () => userOr("/login"),
  component: lazyRouteComponent(() => import("@/app/soloroom/page")),
});
const multiRoom = createRoute({
  getParentRoute: () => root,
  path: "/multiroom",
  loader: async () => {
    const user = await userOr("/login");
    if (!isGoogleChrome()) throw redirect({ to: "/unsupported" });
    return user;
  },
  component: lazyRouteComponent(() => import("@/app/multiroom/page")),
});
const login = createRoute({
  getParentRoute: () => root,
  path: "/login",
  // The API puts this in the address when a login failed (api/src/login.ts).
  validateSearch: ({ failed }): { failed?: string } => (typeof failed === "string" ? { failed } : {}),
  component: lazyRouteComponent(() => import("@/app/login/page")),
});
const signup = createRoute({
  getParentRoute: () => root,
  path: "/signup",
  beforeLoad: () => {
    throw redirect({ to: "/login" });
  },
});

export const router = createRouter({
  routeTree: root.addChildren([
    home,
    soloRoom,
    multiRoom,
    login,
    signup,
    page("/lp", lazyRouteComponent(() => import("@/app/lp/page"))),
    page("/terms", lazyRouteComponent(() => import("@/app/terms/page"))),
    page("/privacy", lazyRouteComponent(() => import("@/app/privacy/page"))),
    page("/unsupported", lazyRouteComponent(() => import("@/app/unsupported/page"))),
  ]),
  // Loads once each time a page is opened. router.invalidate() loads again.
  defaultStaleTime: Infinity,
  defaultGcTime: 0,
  scrollRestoration: true,
  defaultNotFoundComponent: NotFound,
  defaultErrorComponent: () => <h1>An unexpected error has occurred.</h1>,
  defaultOnCatch: (error) => void captureException(error),
});

declare module "@tanstack/react-router" {
  interface Register {
    router: typeof router;
  }
}
