import { screen, within } from "@testing-library/react";
import { renderPage } from "../render";
import Lp from "@/app/lp/page";

// jsdomにはIntersectionObserverがないため、置き換える
vi.mock("react-intersection-observer", () => ({
  useInView: () => [() => {}, true],
}));

describe("Lp", () => {
  it.each([
    ["シンプルな画面構成", "/lp/feature_card1.webp"],
    ["サボり判定", "/lp/feature_card2.webp"],
    ["作業時間をポイント化", "/lp/feature_card3.webp"],
  ])("特徴カード「%s」に %s を表示する", async (title, path) => {
    await renderPage(<Lp />);

    const card = screen.getByText(title).parentElement as HTMLElement;
    const src = within(card).getByAltText("card_image").getAttribute("src");

    expect(decodeURIComponent(src ?? "")).toContain(path);
  });

  it("PC用ヘッダーの「ログイン」は、buttonに入っていない /login へのリンクである", async () => {
    await renderPage(<Lp />);

    // headerは、PC用、スマホ用の順に並んでいる
    const [pcHeader] = screen.getAllByRole("banner");
    const login = within(pcHeader).getByRole("link", { name: "ログイン" });

    expect(login).toHaveAttribute("href", "/login");
    expect(login.closest("button")).toBeNull();
  });

  it("スマホ用ヘッダーのメニューのチェックボックスに「メニューを開く」という名前がある", async () => {
    await renderPage(<Lp />);

    const toggle = screen.getByRole("checkbox", { name: "メニューを開く" });

    // headerは、PC用、スマホ用の順に並んでいる
    const [, spHeader] = screen.getAllByRole("banner");
    expect(spHeader).toContainElement(toggle);
  });
});
