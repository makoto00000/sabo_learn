import { expect, Page, test } from "@playwright/test";
import { closeWelcome, loginAs, newUser } from "./helpers";

const coins = (page: Page) => page.getByTestId("userInfo").locator("[class*='coinCount']");

test("ショップ: 音楽を買うと、コインが減り、購入済みになる", async ({ page, context, request, baseURL }) => {
  await loginAs(context, await newUser(request, 1200), baseURL!);
  await page.goto("/");
  await closeWelcome(page);
  await page.locator("#shop").click();
  await page.getByText("Music", { exact: true }).click();

  const song = page.locator("tbody tr").first();
  const price = Number(await song.locator("p").textContent());
  expect(price).toBeGreaterThan(0);
  await song.getByRole("button", { name: "購入" }).click();
  await page.locator("[class*='applyButton']").click();
  await expect(song.getByRole("button", { name: "購入済" })).toBeVisible();
  await expect(coins(page)).toHaveText(String(1200 - price));

  await page.reload();
  await expect(coins(page)).toHaveText(String(1200 - price));
});

test("ショップ: コインが足りなければ、買えない", async ({ page, context, request, baseURL }) => {
  await loginAs(context, await newUser(request, 0), baseURL!);
  await page.goto("/");
  await closeWelcome(page);
  await page.locator("#shop").click();
  await page.getByText("Music", { exact: true }).click();
  await page.locator("tbody tr").first().getByRole("button", { name: "購入" }).click();
  await expect(page.getByText("所持コインが不足しています")).toBeVisible();
  await expect(page.locator("[class*='applyButton']")).toBeDisabled();
});

test("壁紙: 買った壁紙を、部屋ごとに設定できる", async ({ page, context, request, baseURL }) => {
  await loginAs(context, await newUser(request, 5000), baseURL!);
  await page.goto("/");
  await closeWelcome(page);
  await page.locator("#shop").click();
  await page.getByAltText("wallpaper image").first().click();
  await page.locator("[class*='applyButton']").click();
  await expect(page.getByText("購入済", { exact: true })).toHaveCount(1);

  // The rooms in the order on the screen
  const chosen = async () => page.getByAltText("wallpaper image").evaluateAll((all) => all.map((i) => (i as HTMLImageElement).src));
  await page.locator("#setting").click();
  const [solo, multi] = await chosen();
  for (const room of [0, 1]) {
    await page.getByText("変更する").nth(room).click({ force: true });
    await page.getByText("この背景を設定").last().click({ force: true });
    await expect(page.getByText("選択中")).toHaveCount(1);
    await page.getByAltText("prev button image").click();
  }

  await page.reload();
  await page.locator("#setting").click();
  const [newSolo, newMulti] = await chosen();
  expect(newSolo).toBe(newMulti);
  expect([solo, multi]).not.toContain(newSolo);
});
