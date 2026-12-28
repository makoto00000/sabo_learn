import { APIRequestContext, BrowserContext, expect, Page } from "@playwright/test";

const API_URL = process.env.E2E_API_URL ?? "http://localhost:8787";

export type TestUser = { name: string; token: string };

// The only login on the screen is Google, which a test cannot use. So each test asks the API for its own
// new user (api/test/e2e-server.ts) and carries the token in the app's cookie.
export async function newUser(request: APIRequestContext, coin = 0): Promise<TestUser> {
  const name = `e2e${Date.now()}${Math.floor(Math.random() * 1000)}`;
  const res = await request.post(`${API_URL}/e2e/users`, { data: { name, coin } });
  expect(res.status(), await res.text()).toBe(201);
  return { name, token: (await res.json()).token };
}

export async function loginAs(context: BrowserContext, user: TestUser, baseURL: string) {
  await context.addCookies([
    { name: "token", value: user.token, url: baseURL, httpOnly: true },
  ]);
}

// Skips the welcome guide, which only a new user sees.
export async function closeWelcome(page: Page) {
  await page.getByRole("button", { name: "キャンセル" }).click();
  await expect(page.getByText("Sabo Learnへようこそ!")).toBeHidden();
}

export async function enterSoloRoom(page: Page, context: BrowserContext, request: APIRequestContext, baseURL: string) {
  await loginAs(context, await newUser(request), baseURL);
  await page.goto("/soloroom");
  await page.getByText("自習室へ移動").click();
  await expect(page.getByText("Studying", { exact: true })).toBeVisible();
}
