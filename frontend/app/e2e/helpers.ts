import { APIRequestContext, BrowserContext, expect, Page } from "@playwright/test";

const API_URL = process.env.E2E_API_URL ?? "http://localhost:3000";

export type TestUser = { name: string; token: string };

// The only login on the screen is Google, which a test cannot use. The sign-up API is still in the
// backend, so each test makes its own new user there and carries the token in the app's cookie.
export async function newUser(request: APIRequestContext): Promise<TestUser> {
  const id = `${Date.now()}${Math.floor(Math.random() * 1000)}`;
  const name = `e2e${id}`;
  const res = await request.post(`${API_URL}/api/v1/user`, {
    data: { user: { name, email: `${name}@example.com`, password: "password1234" } },
  });
  expect(res.status(), await res.text()).toBe(201);
  return { name, token: (await res.json()).user.token };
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
