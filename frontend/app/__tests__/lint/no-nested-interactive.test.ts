import { RuleTester } from "eslint";
import typescript from "typescript-eslint";
import rule from "../../lint/no-nested-interactive.mjs";

// it, describe and afterAll are those of Vitest.
new RuleTester({
  languageOptions: { parser: typescript.parser as never, parserOptions: { ecmaFeatures: { jsx: true } } },
}).run("no-nested-interactive", rule as never, {
  valid: [
    {
      filename: "src/app/sample/HeaderLink.tsx",
      code: `import { Link } from "@tanstack/react-router";
export const HeaderLink = () => <Link className="button" to="/login">ログイン</Link>;`,
    },
    {
      filename: "src/app/sample/Actions.tsx",
      code: `import { Link } from "@tanstack/react-router";
export const Actions = ({ save }: { save: () => void }) => (
  <div>
    <button type="button" onClick={save}><span>保存</span></button>
    <Link to="/"><img src="/logo.png" alt="トップ" /></Link>
  </div>
);`,
    },
    {
      filename: "src/app/sample/IconButton.tsx",
      code: `import { Link } from "lucide-react";
export const Copy = ({ copy }: { copy: () => void }) => <button type="button" aria-label="コピー" onClick={copy}><Link /></button>;`,
    },
    {
      filename: "src/app/sample/AsChild.tsx",
      code: `import { Link } from "@tanstack/react-router";
import { Button } from "@/app/components/Button";
export const Start = () => <Button asChild><Link to="/start">始める</Link></Button>;`,
    },
    {
      filename: "src/app/sample/List.tsx",
      code: `export const List = ({ items }: { items: string[] }) => (
  <ul>{items.map((item) => <li key={item}><a href={item}>{item}</a><button type="button">削除</button></li>)}</ul>
);`,
    },
    {
      filename: "src/app/sample/LabelField.tsx",
      code: `export const Agree = () => <label>同意する<input type="checkbox" /></label>;`,
    },
  ],
  invalid: [
    {
      filename: "src/app/sample/LoginButton.tsx",
      code: `import { Link } from "@tanstack/react-router";
export const Login = () => <button className="login"><Link to="/login">ログイン</Link></button>;`,
      errors: 1,
    },
    {
      filename: "src/app/sample/Card.tsx",
      code: `import { Link } from "@tanstack/react-router";
export const Card = ({ buy }: { buy: () => void }) => (
  <Link to="/shop">
    <div><p>壁紙</p><button type="button" onClick={buy}>購入</button></div>
  </Link>
);`,
      errors: 1,
    },
    {
      filename: "src/app/sample/Help.tsx",
      code: `export const Help = ({ url }: { url?: string }) => <button type="button">{url ? <a href={url}>ヘルプ</a> : "準備中"}</button>;`,
      errors: 1,
    },
    {
      filename: "src/app/sample/Custom.tsx",
      code: `import { Link as RouterLink } from "react-router-dom";
import Button from "@/app/components/Button";
export const Custom = () => <RouterLink to="/room"><Button>入室</Button></RouterLink>;`,
      errors: 1,
    },
    {
      filename: "src/app/sample/Role.tsx",
      code: `export const Row = ({ open }: { open: () => void }) => (
  <div role="button" tabIndex={0} onClick={open}><a href="/detail">詳細</a></div>
);`,
      errors: 1,
    },
    {
      filename: "src/app/sample/Variable.tsx",
      code: `export function Variable() {
  const link = <a href="/terms">規約</a>;
  return <button type="button">{link}</button>;
}`,
      errors: 1,
    },
    {
      filename: "src/app/sample/Local.tsx",
      code: `const PrimaryButton = ({ children }: { children: React.ReactNode }) => <button className="primary">{children}</button>;
export const Local = () => <PrimaryButton><a href="/start">始める</a></PrimaryButton>;`,
      errors: 1,
    },
  ],
});
