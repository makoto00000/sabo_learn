import { defineConfig, devices } from "@playwright/test";

// E2E tests run against the built screens (Next.js or Vite, port 4000) and the API (api/, port 8787).
// How to start them: .github/workflows/e2e_test.yml
export default defineConfig({
  testDir: "./e2e",
  // A retry would hide a flaky test from the auto-merge verdict, which trusts this run.
  retries: 0,
  forbidOnly: !!process.env.CI,
  reporter: process.env.CI ? [["list"], ["html", { open: "never" }]] : "list",
  use: {
    baseURL: process.env.E2E_BASE_URL ?? "http://localhost:4000",
    trace: "retain-on-failure",
    screenshot: "only-on-failure",
  },
  projects: [{ name: "chromium", use: { ...devices["Desktop Chrome"] } }],
});
