import { expect, test } from "@playwright/test";
import { closeWelcome, loginAs, newUser } from "./helpers";

test("ホーム: ログインすると、名前と部屋の選択が表示される", async ({ page, context, request, baseURL }) => {
  const user = await newUser(request);
  await loginAs(context, user, baseURL!);
  await page.goto("/");
  await closeWelcome(page);
  await expect(page.getByTestId("userInfo")).toContainText(user.name);
  await expect(page.locator("#solo")).toBeVisible();
  await expect(page.locator("#multi")).toBeVisible();
});
