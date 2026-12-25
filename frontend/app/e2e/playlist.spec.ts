import { expect, Page, test } from "@playwright/test";
import { closeWelcome, loginAs, newUser } from "./helpers";

// A new user's playlist holds the default songs in the order of the seed data.
async function openPlaylist(page: Page) {
  await page.goto("/");
  await closeWelcome(page);
  await page.locator("#setting").click();
  await page.getByText("Music", { exact: true }).click();
}

async function order(page: Page) {
  return page.locator("tbody").nth(1).locator("[class*='titleInfo'] > div:first-child").allTextContents();
}

async function saveAndReload(page: Page) {
  const register = page.getByRole("button", { name: "登録" });
  await expect(register).toBeEnabled();
  await register.click();
  await expect(register).toBeDisabled();
  await page.reload();
  await page.locator("#setting").click();
  await page.getByText("Music", { exact: true }).click();
}

test("プレイリスト: マウスで並べ替えて登録すると、順番が保存される", async ({ page, context, request, baseURL }) => {
  await loginAs(context, await newUser(request), baseURL!);
  await openPlaylist(page);
  const before = await order(page);
  expect(before.length).toBeGreaterThanOrEqual(2);

  const grips = page.locator("tbody").nth(1).getByAltText("grab icon");
  const from = (await grips.first().boundingBox())!;
  const to = (await grips.last().boundingBox())!;
  await page.mouse.move(from.x + from.width / 2, from.y + from.height / 2);
  await page.mouse.down();
  await page.mouse.move(to.x + to.width / 2, to.y + to.height / 2 + 10, { steps: 15 });
  await page.mouse.up();
  await page.waitForTimeout(100); // dnd-kit ignores clicks for 50 ms after a drop

  const expected = [...before.slice(1), before[0]];
  await expect.poll(() => order(page)).toEqual(expected);
  await saveAndReload(page);
  await expect.poll(() => order(page)).toEqual(expected);
});

test("プレイリスト: キーボードで並べ替えられる", async ({ page, context, request, baseURL }) => {
  await loginAs(context, await newUser(request), baseURL!);
  await openPlaylist(page);
  const before = await order(page);

  await page.locator("tbody").nth(1).getByAltText("grab icon").first().focus();
  await page.keyboard.press("Space");
  await page.waitForTimeout(300); // dnd-kit starts listening for arrow keys after the pickup is rendered
  await page.keyboard.press("ArrowDown");
  await page.waitForTimeout(300);
  await page.keyboard.press("Space");

  await expect.poll(() => order(page)).toEqual([before[1], before[0], ...before.slice(2)]);
});
