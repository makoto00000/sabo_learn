import { fileURLToPath } from "node:url";
import { defineConfig } from "vite";

// The same screens (src/app) are built by Next.js and by Vite until Next.js is removed.
// Where they use Next.js, Vite gives them the file in src/vite instead.
const here = (path: string) => fileURLToPath(new URL(path, import.meta.url));
const api = { "/api": process.env.API_URL ?? "http://localhost:8787" };
const fromEnv = (names: string[]) =>
  Object.fromEntries(names.map((name) => [`process.env.${name}`, JSON.stringify(process.env[name] ?? "")]));

export default defineConfig({
  resolve: {
    alias: {
      "next/image": here("src/vite/Image.tsx"),
      "next/link": here("src/vite/Link.tsx"),
      "next/navigation": here("src/vite/navigation.ts"),
      "@/app/utils/Actions": here("src/vite/actions.ts"),
      "@/app/utils/logOut": here("src/vite/logOut.ts"),
      "@/app/components/login/GoogleButton": here("src/vite/GoogleButton.tsx"),
      "@": here("src"),
    },
  },
  // None of these is a secret: everyone who opens the page can read them.
  define: fromEnv(["GOOGLE_CLIENT_ID", "NEXT_PUBLIC_GA_ID", "NEXT_PUBLIC_SOCKET_SERVER_URL"]),
  // "use client" is for Next.js. Vite does not need to say on every build that it means nothing here.
  build: { rolldownOptions: { checks: { moduleLevelDirective: false } } },
  server: { port: 4000, strictPort: true, proxy: api },
  preview: { port: 4000, strictPort: true, proxy: api },
});
