import { expect, Page, test } from "@playwright/test";

const API_URL = process.env.E2E_API_URL ?? "http://localhost:8787";

test.skip(process.env.E2E_FRONT === "next", "Next.js logs in through next-auth, which a test cannot stand in for");

// Draws the button in place of Google. Like the real one, it puts a word in a cookie and in the form (api/src/login.ts).
async function fakeGoogle(page: Page, credential: string) {
  const script = ({ credential }: { credential: string }) => {
    let uri = "";
    const id = {
      initialize: (options: { login_uri: string }) => (uri = options.login_uri),
      renderButton: (place: HTMLElement) => {
        document.cookie = "g_csrf_token=word; path=/";
        const form = Object.assign(document.createElement("form"), { method: "POST", action: uri });
        for (const [name, value] of Object.entries({ credential, g_csrf_token: "word" }))
          form.append(Object.assign(document.createElement("input"), { type: "hidden", name, value }));
        form.append(Object.assign(document.createElement("button"), { textContent: "Googleで続行" }));
        place.append(form);
      },
    };
    Object.assign(window, { google: { accounts: { id } } });
  };
  await page.route("https://accounts.google.com/gsi/client**", (route) =>
    route.fulfill({ contentType: "text/javascript", body: `(${script})(${JSON.stringify({ credential })})` }),
  );
}

test("ログイン: Googleのボタンでログインすると、ホームが開き、ログインが続く", async ({ page, request }) => {
  const sub = `google-${Date.now()}`;
  const res = await request.post(`${API_URL}/e2e/google`, { data: { sub, name: sub, email: `${sub}@example.com` } });
  await fakeGoogle(page, (await res.json()).token);
  await page.goto("/login");
  await page.getByRole("button", { name: "Googleで続行" }).click();

  await expect(page).toHaveURL(/\/$/);
  await expect(page.getByTestId("userInfo")).toContainText(sub);
  await page.reload();
  await expect(page.getByTestId("userInfo")).toContainText(sub);
});

test("ログイン: 失敗すると、ログイン画面に戻り、失敗したと表示される", async ({ page }) => {
  await fakeGoogle(page, "not a token");
  await page.goto("/login");
  await page.getByRole("button", { name: "Googleで続行" }).click();

  await expect(page.getByText("ログインに失敗しました")).toBeVisible();
  await page.goto("/");
  await expect(page).toHaveURL(/\/lp$/);
});
