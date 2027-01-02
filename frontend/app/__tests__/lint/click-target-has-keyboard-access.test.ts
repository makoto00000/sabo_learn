import { RuleTester } from "eslint";
import typescript from "typescript-eslint";
import rule from "../../lint/click-target-has-keyboard-access.mjs";

// it, describe and afterAll are those of Vitest.
new RuleTester({
  languageOptions: { parser: typescript.parser as never, parserOptions: { ecmaFeatures: { jsx: true } } },
}).run("click-target-has-keyboard-access", rule as never, {
  valid: [
    {
      filename: "src/app/sample/Questions.tsx",
      code: `export default function Questions({ items, toggle }) {
  return items.map((item, index) => (
    <div key={index}>
      <button type="button" onClick={() => toggle(index)}><span>{item.question}</span></button>
    </div>
  ));
}`,
    },
    {
      filename: "src/app/sample/ScrollMenu.tsx",
      code: `import { Link as Scroll } from "react-scroll";
export const Menu = () => <Scroll to="about" href="#about" smooth>概要</Scroll>;`,
    },
    {
      filename: "src/app/sample/RouterLink.tsx",
      code: `import { Link } from "@tanstack/react-router";
export const Back = () => <Link to="/">戻る</Link>;`,
    },
    {
      filename: "src/app/sample/ConfirmModal.tsx",
      code: `export const Modal = ({ closeModal, buy }) => (
  <div onClick={() => closeModal()}>
    <div>
      <button onClick={closeModal}>キャンセル</button>
      <button onClick={() => buy()}>購入</button>
    </div>
  </div>
);`,
    },
    {
      filename: "src/app/sample/Dialog.tsx",
      code: `export const Dialog = ({ onClose, children }) => (
  <div onClick={onClose}>
    <div role="dialog" onClick={(e) => e.stopPropagation()}>{children}</div>
  </div>
);`,
    },
    {
      filename: "src/app/sample/Backdrop.tsx",
      code: `export function Panel({ finish }) {
  const handleClick = (e) => {
    if (e.target === e.currentTarget) finish();
  };
  return <div onClick={handleClick}><p>本文</p></div>;
}`,
    },
    {
      filename: "src/app/sample/Wrapper.tsx",
      code: `export const Enter = ({ start }) => <div onClick={() => start()}><button>自習室へ移動</button></div>;`,
    },
    {
      filename: "src/app/sample/RoleButton.tsx",
      code: `export const Open = ({ open, onKey }) => <div role="button" tabIndex={0} onClick={open} onKeyDown={onKey}>開く</div>;`,
    },
    {
      filename: "src/app/sample/Listbox.tsx",
      code: `export const List = ({ items, select, onKey }) => (
  <ul role="listbox" tabIndex={0} onKeyDown={onKey}>
    {items.map((item) => <li key={item} role="option" onClick={() => select(item)}>{item}</li>)}
  </ul>
);`,
    },
    {
      filename: "src/app/sample/ImageButton.tsx",
      code: `import Image from "@/app/components/elements/Image";
export const Play = ({ play }) => <button type="button" onClick={play}><Image src="/play.png" alt="再生" /></button>;`,
    },
    {
      filename: "src/app/sample/Spread.tsx",
      code: `export const Handle = ({ attributes, grab }) => <div {...attributes} onClick={grab}>つかむ</div>;`,
    },
  ],
  invalid: [
    {
      filename: "src/app/sample/Questions.tsx",
      code: `export default function Questions({ items, toggle }) {
  return items.map((item, index) => (
    <div key={index}>
      <div onClick={() => toggle(index)}><div>{item.question}</div></div>
    </div>
  ));
}`,
      errors: 1,
    },
    {
      filename: "src/app/sample/ScrollMenu.tsx",
      code: `import { Link as Scroll } from "react-scroll";
export const Menu = () => (
  <ul>
    <li><Scroll to="about" smooth>概要</Scroll></li>
    <li><Scroll to="price" smooth>料金</Scroll></li>
  </ul>
);`,
      errors: 2,
    },
    {
      filename: "src/app/sample/ScrollLibrary.tsx",
      code: `import * as Library from "react-scroll";
export const Top = () => <Library.Link to="top">上へ</Library.Link>;`,
      errors: 1,
    },
    {
      filename: "src/app/sample/Tabs.tsx",
      code: `export const Tabs = ({ show }) => (
  <ul>
    <li onClick={() => show("a")}>A</li>
    <li role="tab" onClick={() => show("b")}>B</li>
  </ul>
);`,
      errors: 2,
    },
    {
      filename: "src/app/sample/PlayImage.tsx",
      code: `import Image from "@/app/components/elements/Image";
export const Play = ({ play }) => <Image src="/play.png" alt="再生" onClick={() => { play(); }} />;`,
      errors: 1,
    },
    {
      filename: "src/app/sample/Logout.tsx",
      code: `export const Logout = ({ logOut }) => <a className="menu" onClick={logOut}>ログアウト</a>;`,
      errors: 1,
    },
    {
      filename: "src/app/sample/RoleOnly.tsx",
      code: `export const Open = ({ open }) => <span role="button" onClick={open}>開く</span>;`,
      errors: 1,
    },
    {
      filename: "src/app/sample/FocusOnly.tsx",
      code: `export const Save = ({ save }) => <div role="button" tabIndex={0} onClick={save}>保存</div>;`,
      errors: 1,
    },
    {
      filename: "src/app/sample/CloseMark.tsx",
      code: `export const Close = ({ onClose }) => <div onClick={onClose}>×</div>;`,
      errors: 1,
    },
  ],
});
