import { execFileSync } from "node:child_process";
import { run } from "../../lint/try.mjs";

const PAGE = "src/app/sample/page.tsx";
const RULE = `export default {
  meta: { type: "problem", schema: [] },
  create: (context) => ({ 'JSXIdentifier[name="marquee"]': (node) => context.report({ node, message: "使わない" }) }),
};`;
const valid = [{ filename: PAGE, code: "const a = <p />;" }];
const invalid = [{ filename: PAGE, code: "const a = <marquee />;", errors: 1 }];
const made = (changes = {}) => ({ files: ["src/**/*.tsx"], made: { name: "no-marquee", code: RULE, valid, invalid, ...changes } });
const existing = (name: string, options: unknown[] = []) => ({ files: ["src/**/*.tsx"], existing: { name, options } });
const text = (code: string, path = PAGE, set = "now") => ({ set, path, code });

describe("作られたルールを試す", () => {
  it("自作のルールで、違反の場所を返す", async () => {
    const texts = [text("const a = <p />;"), text("const a = (\n  <marquee />\n);", PAGE, "before"), text("const a = <marquee />;", "src/a.ts", "other")];

    expect(await run({ rule: made(), texts: texts.slice(0, 2) })).toEqual({ hits: [{ set: "before", path: PAGE, line: 2, end: 2, text: "<marquee />", message: "使わない" }] });
  });

  it("対象ではないファイルでは、違反を出さない", async () => {
    expect(await run({ rule: made(), texts: [text("export const a = 1;", "src/a.ts")] })).toEqual({ hits: [] });
  });

  it("コードに書かれた「検査を止める」コメントに従わない", async () => {
    const { hits } = await run({ rule: made(), texts: [text("/* eslint-disable */\nconst a = <marquee />;")] });
    expect(hits).toHaveLength(1);
  });

  it("既存のルールを、設定つきで使う", async () => {
    const { hits } = await run({ rule: existing("react/forbid-elements", [{ forbid: ["marquee"] }]), texts: [text("const a = <marquee />;")] });
    expect(hits).toHaveLength(1);
  });

  it.each([
    ["もう有効なルール", existing("local/form-control-has-name"), "もう有効"],
    ["知らないルール", existing("jsx-a11y/none"), "一覧にない"],
    ["no-restricted-で始まるルール", existing("no-restricted-syntax"), "使わない"],
    ["もうある名前", made({ name: "form-control-has-name" }), "もうある"],
    ["例のテストに落ちるルール", made({ valid: invalid }), "例のテストに落ちた"],
    ["createがないルール", made({ code: "export default {};" }), "create がない"],
    ["文法の誤り", made({ code: "export default {" }), "1行目"],
    ["import", made({ code: `import fs from "node:fs";\n${RULE}` }), "1行目"],
    ["import()", made({ code: `${RULE}\nimport("node:fs");` }), "5行目"],
    ["process", made({ code: `${RULE}\nprocess.exit(0);` }), "process"],
    ["Function", made({ code: `${RULE}\nnew Function("1")();` }), "Function"],
    ["途中で止まるルール", made({ code: RULE.replace("({ ", '({ JSXText() { throw new Error("E"); }, ') }), "途中で止まった"],
    ["違反する例がないルール", made({ invalid: [] }), "どちらも要る"],
  ])("%sは、理由を返す", async (_, rule, reason) => {
    expect((await run({ rule, texts: [text("const a = <p>a</p>;")] })).error).toContain(reason);
  });

  it("読めないコードがあれば、理由を返す", async () => {
    expect((await run({ rule: made(), texts: [text("const a = <p>;")] })).error).toContain("コードを読めない");
  });

  it("ルールの一覧に、有効かどうかが出る", () => {
    const list = execFileSync("node", ["lint/try.mjs", "rules"], { encoding: "utf8" }).split("\n");
    expect(list.filter((line) => line.startsWith("有効 local/form-control-has-name: "))).toHaveLength(1);
    expect(list.filter((line) => line.startsWith("　　 jsx-a11y/control-has-associated-label: "))).toHaveLength(1);
    expect(list.filter((line) => line.startsWith("警告 jsx-a11y/alt-text: "))).toHaveLength(1);
  });
});
