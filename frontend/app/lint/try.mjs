// Tries a rule that Claude proposes, before anybody uses it. Called by .github/workflows/recurrence_attempt.yml.
//   node lint/try.mjs rules          prints every rule there is and whether it is on
//   node lint/try.mjs run JOB.json   JOB: { rule, texts: [{ set, path, code }] }. Prints { error } or { hits: [{ set, path, line, end, text, message }] }
// run executes code that Claude wrote: only in a container without network and secrets.
import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { ESLint, Linter, RuleTester } from "eslint";
import { builtinRules } from "eslint/use-at-your-own-risk";
import typescript from "typescript-eslint";

const APP = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const LANGUAGE = { parser: typescript.parser, parserOptions: { ecmaFeatures: { jsx: true } } };
const LEVELS = ["　　", "警告", "有効"];

const config = await new ESLint({ cwd: APP }).calculateConfigForFile(`${APP}/src/app/lp/page.tsx`);
const levelOf = (name) => config.rules[name]?.[0] ?? 0;

const every = () =>
  [
    ...builtinRules,
    ...Object.entries(config.plugins)
      .filter(([prefix]) => prefix !== "@")
      .flatMap(([prefix, plugin]) => Object.entries(plugin.rules ?? {}).map(([name, rule]) => [`${prefix}/${name}`, rule])),
  ].filter(([, rule]) => !rule.meta?.deprecated && !rule.meta?.docs?.requiresTypeChecking);

// A rule looks at the code it is given and needs nothing else. This is no wall: the container is.
function needsMore(code) {
  const found = new Linter().verify(code, {
    linterOptions: { noInlineConfig: true },
    languageOptions: { sourceType: "module", globals: { eval: "off", Function: "off", globalThis: "off" } },
    rules: {
      "no-undef": "error",
      "no-restricted-syntax": ["error", ...["ImportDeclaration", "ImportExpression", "ExportAllDeclaration", "ExportNamedDeclaration[source]", "MetaProperty"]],
    },
  });
  return found.length ? `${found[0].line}行目: ${found[0].message}` : undefined;
}

async function load(rule) {
  const fail = (error) => ({ error });
  if (rule.existing) {
    const { name, options } = rule.existing;
    if (name.startsWith("no-restricted-")) return fail(`${name} は使わない。自作のルールにする`);
    if (!every().some(([known]) => known === name)) return fail(`${name} というルールは一覧にない`);
    if (levelOf(name) === 2) return fail(`${name} は、もう有効になっている`);
    return { name, options };
  }
  const { name, code, valid, invalid } = rule.made;
  if (every().some(([known]) => known === `local/${name}`)) return fail(`local/${name} は、もうある`);
  if (!valid.length || !invalid.length) return fail("違反しない例と違反する例が、どちらも要る");
  const more = needsMore(code);
  if (more) return fail(`ルールが読めないか、使えないものを使っている（import、require、processなど）。${more}`);
  let made;
  try {
    made = (await import(`data:text/javascript;base64,${Buffer.from(code).toString("base64")}`)).default;
  } catch (e) {
    return fail(`ルールを読み込めない: ${e.message}`);
  }
  if (typeof made?.create !== "function") return fail("default exportに create がない");
  try {
    RuleTester.describe = RuleTester.it = (_, test) => test();
    new RuleTester({ languageOptions: LANGUAGE }).run(name, made, { valid, invalid });
  } catch (e) {
    return fail(`ルールの例のテストに落ちた: ${e.message}`);
  }
  return { name: `local/${name}`, options: [], made };
}

export async function run({ rule, texts }) {
  const { error, name, options, made } = await load(rule);
  if (error) return { error };

  const linter = new Linter({ cwd: APP });
  const use = {
    files: rule.files,
    linterOptions: { noInlineConfig: true },
    languageOptions: LANGUAGE,
    settings: config.settings,
    plugins: made ? { local: { rules: { [name.slice("local/".length)]: made } } } : Object.fromEntries(Object.entries(config.plugins).filter(([prefix]) => prefix !== "@")),
    rules: { [name]: ["error", ...options] },
  };
  const hits = [];
  for (const { set, path, code } of texts) {
    try {
      // A file that the rule is not for gives one message without a rule.
      for (const m of linter.verify(code, [use], { filename: `${APP}/${path}` })) {
        if (m.fatal) return { error: `コードを読めない（${set} ${path}:${m.line}）: ${m.message}` };
        if (m.ruleId === name) hits.push({ set, path, line: m.line, end: m.endLine ?? m.line, text: code.split("\n")[m.line - 1].trim(), message: m.message });
      }
    } catch (e) {
      return { error: `ルールが途中で止まった（${set} ${path}）: ${e.message.slice(0, 600)}` };
    }
  }
  return { hits };
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) {
  const [command, job] = process.argv.slice(2);
  if (command === "rules") for (const [name, rule] of every()) console.log(`${LEVELS[levelOf(name)]} ${name}: ${rule.meta?.docs?.description ?? ""}`);
  else console.log(JSON.stringify(await run(JSON.parse(readFileSync(job, "utf8")))));
}
