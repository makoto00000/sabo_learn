import { expect, test } from "@playwright/test";
import { loginAs, newUser } from "./helpers";

const STEPS = [
  "Solo Room",
  "Multi Room",
  "コインを獲得",
  "アイテムショップ",
  "セッティング",
  "さっそく作業を開始しよう！",
];

test("初回ガイド: 次へ・戻る・完了で進み、終えると次は出ない", async ({ page, context, request, baseURL }) => {
  await loginAs(context, await newUser(request), baseURL!);
  await page.goto("/");
  await page.getByRole("button", { name: "使い方を見る" }).click();

  const title = page.locator(".driver-popover-title");
  const next = page.getByRole("button", { name: "次へ", exact: true });
  await expect(title).toHaveText(STEPS[0]);
  await next.click();
  await expect(title).toHaveText(STEPS[1]);
  await page.getByRole("button", { name: "戻る", exact: true }).click();
  await expect(title).toHaveText(STEPS[0]);

  for (const step of STEPS.slice(1)) {
    await next.click();
    await expect(title).toHaveText(step);
  }
  await page.getByRole("button", { name: "完了", exact: true }).click();
  await expect(page.locator(".driver-popover")).toHaveCount(0);

  await page.reload();
  await expect(page.locator("#solo")).toBeVisible();
  await expect(page.getByText("Sabo Learnへようこそ!")).toHaveCount(0);
});
