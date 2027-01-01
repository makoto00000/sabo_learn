import { createMemoryHistory, createRootRoute, createRoute, createRouter, RouterProvider } from "@tanstack/react-router";
import { fireEvent, render, screen } from "@testing-library/react";
import { renderPage } from "../render";
import NotFound from "@/app/not-found/page";
import { router as appRouter } from "@/router";

function Broken(): never {
  throw new Error("表示の途中で起きたエラー");
}

// 「/」の表示中にエラーを起こし、アプリのrouterに設定されたエラー画面を出す
async function renderBrokenPage() {
  const root = createRootRoute();
  const router = createRouter({
    routeTree: root.addChildren([createRoute({ getParentRoute: () => root, path: "/", component: Broken })]),
    history: createMemoryHistory({ initialEntries: ["/"] }),
    defaultErrorComponent: appRouter.options.defaultErrorComponent,
  });
  await router.load();
  render(<RouterProvider router={router as never} />);
}

describe("エラー画面", () => {
  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("画面の表示中にエラーが起きると、「エラーが起きました。」を表示する", async () => {
    await renderBrokenPage();

    expect(screen.getByRole("heading", { name: "エラーが起きました。" })).toBeInTheDocument();
  });

  it("「もう一度読み込む」を押すと、ページを読み込み直す", async () => {
    await renderBrokenPage();
    const reload = vi.fn();
    vi.stubGlobal("location", { reload });

    fireEvent.click(screen.getByRole("button", { name: "もう一度読み込む" }));

    expect(reload).toHaveBeenCalledTimes(1);
  });

  it("「トップへ戻る」は、アプリ内の移動にせず、ブラウザに / を開かせる", async () => {
    await renderBrokenPage();
    const link = screen.getByRole("link", { name: "トップへ戻る" });
    expect(link).toHaveAttribute("href", "/");

    // アプリ内の移動にするリンクは、ブラウザの移動を止める。jsdomはページを移動できないので、調べたあとに止める
    let stoppedByApp: boolean | undefined;
    document.addEventListener("click", (event) => {
      stoppedByApp = event.defaultPrevented;
      event.preventDefault();
    }, { once: true });
    fireEvent.click(link);

    expect(stoppedByApp).toBe(false);
  });

  it("404画面と同じ背景と枠で表示する", async () => {
    await renderBrokenPage();
    await renderPage(<NotFound />);

    const content = screen.getByText("エラーが起きました。").parentElement as HTMLElement;
    const notFoundContent = screen.getByText("ページが見つかりません。").parentElement as HTMLElement;

    expect(content).toHaveClass("content");
    expect(content.className).toBe(notFoundContent.className);
    expect(content.parentElement).toHaveClass("background");
    expect(content.parentElement?.className).toBe(notFoundContent.parentElement?.className);
  });
});
