import { expect, test } from "@playwright/test";

test("LP: ヘッダーのリンクを押すと、そのセクションまでスクロールする", async ({ page }) => {
  await page.goto("/lp");
  const header = page.locator("header");
  for (const [link, heading] of [
    ["使い方", "使い方"],
    ["よくある質問", "よくある質問"],
    ["SaboLearnとは", "SaboLearnとは"],
  ]) {
    const target = page.getByRole("heading", { level: 2, name: heading, exact: true });
    await header.getByText(link, { exact: true }).first().click();
    await expect(target).toBeInViewport();
  }
});

test("LP: ログインしていなければ、ホームを開くとLPに移る", async ({ page }) => {
  await page.goto("/");
  await expect(page).toHaveURL(/\/lp$/);
});
