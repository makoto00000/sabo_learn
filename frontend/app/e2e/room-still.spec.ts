import { expect, test } from "@playwright/test";
import { camera } from "./camera";
import { enterSoloRoom } from "./helpers";

test.use(camera([120]));

test("部屋: 30秒動かずにいると、Sabo?と表示される", async ({ page, context, request, baseURL }) => {
  test.setTimeout(90_000);
  await enterSoloRoom(page, context, request, baseURL!);
  await expect(page.getByText("Sabo?", { exact: true })).toBeVisible({ timeout: 45_000 });
});
