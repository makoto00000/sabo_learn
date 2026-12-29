import { screen, within } from "@testing-library/react";
import { renderPage } from "../render";
import Lp from "@/app/lp/page";

// jsdomにはIntersectionObserverがないため、置き換える
vi.mock("react-intersection-observer", () => ({
  useInView: () => [() => {}, true],
}));

describe("Lpの使い方", () => {
  it.each([
    [/STEP\.1/, "/lp/howto_step1.webp", "step1_image"],
    [/STEP\.2/, "/lp/howto_step2.webp", "step2_image"],
    [/STEP\.3/, "/lp/howto_step3.webp", "step3_image"],
  ])("%s のスマホ用とPC用の画像に %s を表示する", async (title, path, alt) => {
    await renderPage(<Lp />);

    const heading = screen.getByRole("heading", { name: title });
    const step = heading.parentElement?.parentElement as HTMLElement;
    const images = within(step).getAllByRole("img");

    expect(images).toHaveLength(2);
    images.forEach((image) => {
      const src = image.getAttribute("src");
      expect(decodeURIComponent(src ?? "")).toContain(path);
      expect(image).toHaveAttribute("alt", alt);
    });
  });
});
