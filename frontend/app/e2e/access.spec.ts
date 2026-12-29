import { expect, test } from "@playwright/test";
import { closeWelcome, loginAs, newUser } from "./helpers";

test("ログイン: ログインせずに部屋を開くと、ログイン画面に移る", async ({ page }) => {
  for (const room of ["/soloroom", "/multiroom"]) {
    await page.goto(room);
    await expect(page).toHaveURL(/\/login$/);
    await expect(page.getByRole("heading", { name: "SaboLearnにログイン" })).toBeVisible();
  }
});

test("ログイン: 新規登録の画面を開くと、ログイン画面に移る", async ({ page }) => {
  await page.goto("/signup");
  await expect(page).toHaveURL(/\/login$/);
  await expect(page.getByRole("heading", { name: "SaboLearnにログイン" })).toBeVisible();
});

// The browser of these tests is Chromium, which does not call itself Google Chrome.
test("部屋: Google Chrome以外で複数人の部屋を開くと、使えないと案内される", async ({ page, context, request, baseURL }) => {
  await loginAs(context, await newUser(request), baseURL!);
  await page.goto("/multiroom");
  await expect(page).toHaveURL(/\/unsupported$/);
});

test("ログアウト: ログアウトすると、ログイン画面に移り、ホームを開けなくなる", async ({ page, context, request, baseURL }) => {
  await loginAs(context, await newUser(request), baseURL!);
  await page.goto("/");
  await closeWelcome(page);
  await page.getByTestId("userInfo").click();
  await page.getByText("Log out").click();
  await expect(page).toHaveURL(/\/login$/);

  await page.goto("/");
  await expect(page).toHaveURL(/\/lp$/);
});
