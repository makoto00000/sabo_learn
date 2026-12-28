import { expect, test } from "@playwright/test";
import { camera } from "./camera";
import { enterSoloRoom } from "./helpers";

test.use(camera([40, 200]));

test("部屋: 動いていれば、Studyingのまま変わらない", async ({ page, context, request, baseURL }) => {
  test.setTimeout(90_000);
  await enterSoloRoom(page, context, request, baseURL!);
  await page.waitForTimeout(40_000); // longer than room-still.spec.ts needs to see "Sabo?"
  await expect(page.getByText("Studying", { exact: true })).toBeVisible();
});
