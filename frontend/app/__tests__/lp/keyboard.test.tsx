import { fireEvent, render, screen, within } from "@testing-library/react";
import { renderPage } from "../render";
import FAQ from "@/app/lp/FAQ";
import Lp from "@/app/lp/page";

// jsdomにはIntersectionObserverがないため、置き換える
vi.mock("react-intersection-observer", () => ({
  useInView: () => [() => {}, true],
}));

const sections = [
  ["SaboLearnとは", "#about"],
  ["サービス特徴", "#feature"],
  ["使い方", "#howto"],
  ["よくある質問", "#faq"],
];

// hrefのないaは、Tabキーで止まらず、linkとしても取れない
describe("LPのヘッダーの項目", () => {
  it.each(sections)("PC用の「%s」は %s へのリンクである", async (name, href) => {
    await renderPage(<Lp />);

    // headerは、PC用、スマホ用の順に並んでいる
    const [pcHeader] = screen.getAllByRole("banner");

    expect(within(pcHeader).getByRole("link", { name })).toHaveAttribute("href", href);
  });

  it.each(sections)("スマホ用の「%s」は %s へのリンクである", async (name, href) => {
    await renderPage(<Lp />);

    const [, spHeader] = screen.getAllByRole("banner");

    expect(within(spHeader).getByRole("link", { name })).toHaveAttribute("href", href);
  });
});

describe("LPのよくある質問", () => {
  it.each([
    "入室した後はどうしたらいいの？",
    "ポイントは何に使える？",
    "どんな勉強をすればいいの？",
    "他の人に部屋や顔を見られるの？",
  ])("「%s」はボタンで、押すたびに開閉の状態が変わる", (name) => {
    render(<FAQ />);

    const question = screen.getByRole("button", { name });
    expect(question).toHaveAttribute("aria-expanded", "false");

    fireEvent.click(question);
    expect(question).toHaveAttribute("aria-expanded", "true");

    fireEvent.click(question);
    expect(question).toHaveAttribute("aria-expanded", "false");
  });
});
