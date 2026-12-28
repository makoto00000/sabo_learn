import "@testing-library/jest-dom";
import { render, screen, within } from "@testing-library/react";
import Lp from "@/app/lp/page";

// jsdomにはIntersectionObserverがないため、置き換える
jest.mock("react-intersection-observer", () => ({
  useInView: () => [() => {}, true],
}));

describe("Lp", () => {
  it.each([
    ["シンプルな画面構成", "/lp/feature_card1.webp"],
    ["サボり判定", "/lp/feature_card2.webp"],
    ["作業時間をポイント化", "/lp/feature_card3.webp"],
  ])("特徴カード「%s」に %s を表示する", (title, path) => {
    render(<Lp />);

    const card = screen.getByText(title).parentElement as HTMLElement;
    const src = within(card).getByAltText("card_image").getAttribute("src");

    expect(decodeURIComponent(src ?? "")).toContain(path);
  });

  it("PC用ヘッダーの「ログイン」は、buttonに入っていない /login へのリンクである", () => {
    render(<Lp />);

    // headerは、PC用、スマホ用の順に並んでいる
    const [pcHeader] = screen.getAllByRole("banner");
    const login = within(pcHeader).getByRole("link", { name: "ログイン" });

    expect(login).toHaveAttribute("href", "/login");
    expect(login.closest("button")).toBeNull();
  });
});
