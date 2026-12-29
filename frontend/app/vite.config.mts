import { fileURLToPath } from "node:url";
import react from "@vitejs/plugin-react";
import { defineConfig } from "vitest/config";

// What the screens read from the environment starts with VITE_. None of it is a secret: everyone who opens the page can read it.
// This file is .mts because package.json must not say "type": "module": react-countup would then be imported as an object, not a component.
export default defineConfig({
  plugins: [react()],
  resolve: { alias: { "@": fileURLToPath(new URL("src", import.meta.url)) } },
  server: { port: 4000, strictPort: true, proxy: { "/api": process.env.API_URL ?? "http://localhost:8787" } },
  test: { include: ["__tests__/**/*.test.{ts,tsx}"], environment: "jsdom", globals: true, setupFiles: ["__tests__/setup.ts"] },
});
