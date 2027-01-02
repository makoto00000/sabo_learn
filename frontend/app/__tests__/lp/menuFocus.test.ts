import { readFileSync } from "node:fs";
import { resolve } from "node:path";

const scss = readFileSync(resolve(__dirname, "../../src/app/lp/lp.module.scss"), "utf8");

// セレクタの { から、対応する } までの中身を返す。見つからなければ空にする
const blockOf = (source: string, selector: string) => {
  const start = source.indexOf(`${selector} {`);
  if (start === -1) return "";
  const open = source.indexOf("{", start);
  let depth = 0;
  for (let i = open; i < source.length; i++) {
    if (source[i] === "{") depth++;
    if (source[i] === "}") depth--;
    if (depth === 0) return source.slice(open + 1, i);
  }
  return "";
};

// jsdomはSCSSの見た目を計算しないため、ファイルに書かれた規則を確かめる
describe("LPのスマホ用メニューのボタン", () => {
  const toggle = blockOf(scss, ".menu__toggle");

  it("キーボードで選んだとき、ラベルに枠線を出す", () => {
    const outline = /(?:^|[\s;])outline:\s*([^;]+);/.exec(blockOf(toggle, "&:focus-visible ~ .menu__btn"))?.[1];

    expect(outline).toBeDefined();
    expect(outline).toMatch(/\b[1-9]\d*px\b/);
    expect(outline).not.toMatch(/\b(?:none|hidden|transparent)\b/);
  });

  it("マウスで選んだときにも当たる :focus は使わない", () => {
    expect(toggle).not.toBe("");
    expect(toggle).not.toMatch(/:focus(?!-visible)/);
  });
});
