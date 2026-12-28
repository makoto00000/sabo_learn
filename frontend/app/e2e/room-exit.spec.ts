import { expect, test } from "@playwright/test";
import { camera } from "./camera";
import { closeWelcome, loginAs, newUser } from "./helpers";

test.use(camera([40, 200]));

test("部屋: 1分続けて退室すると、結果が表示され、コインが100増える", async ({ page, context, request, baseURL }) => {
  test.setTimeout(120_000);
  const dialogs: string[] = [];
  page.on("dialog", async (dialog) => {
    dialogs.push(dialog.type());
    await dialog.accept();
  });
  await loginAs(context, await newUser(request, 500), baseURL!);
  await page.goto("/");
  await closeWelcome(page);
  await page.locator("#solo").click();
  await page.getByText("自習室へ移動").click();
  await expect(page.getByText("Studying", { exact: true })).toBeVisible();
  await page.waitForTimeout(61_000); // 100 coins for every minute
  await page.getByText("Exit", { exact: true }).click();
  await page.getByRole("button", { name: "退室" }).click();

  await expect(page.getByText("お疲れさまでした！")).toBeVisible();
  await page.getByRole("button", { name: "閉じる" }).click();
  await expect(page).toHaveURL(/\/$/);
  await expect(page.getByTestId("userInfo").getByText("600", { exact: true })).toBeVisible();
  expect(dialogs).toEqual([]); // The browser asks "Leave site?" only when someone closes or reloads the room.
});
