import { useRouter as useTanStackRouter, useRouterState } from "@tanstack/react-router";
import { useMemo } from "react";

// Takes the place of next/navigation, with only what the screens use.
export function useRouter() {
  const router = useTanStackRouter();
  return useMemo(
    () => ({
      push: (href: string) => router.history.push(href),
      replace: (href: string) => {
        router.history.replace(href);
        // The address changes a moment later without this, and ResultModal reloads the page at once.
        router.history.flush();
      },
      // Gets the user, the musics and the wallpapers again, and keeps the screen as it is.
      refresh: () => void router.invalidate(),
    }),
    [router],
  );
}

export function useSearchParams() {
  const search = useRouterState({ select: (state) => state.location.searchStr });
  return useMemo(() => new URLSearchParams(search), [search]);
}
