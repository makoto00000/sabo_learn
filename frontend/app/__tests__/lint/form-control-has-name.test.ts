import { RuleTester } from "eslint";
import typescript from "typescript-eslint";
import rule from "../../lint/form-control-has-name.mjs";

// it, describe and afterAll are those of Vitest.
new RuleTester({
  languageOptions: { parser: typescript.parser as never, parserOptions: { ecmaFeatures: { jsx: true } } },
}).run("form-control-has-name", rule as never, {
  valid: [
    {
      name: "AriaLabel",
      code: `
      export default function Menu() {
        return (
          <nav>
            <input id="toggle" type="checkbox" aria-label="メニューを開く" />
            <label htmlFor="toggle"><span></span></label>
          </nav>
        );
      }
      `,
    },
    {
      name: "HtmlFor",
      code: `
      export default function Form() {
        return (
          <form>
            <label htmlFor="email">メールアドレス</label>
            <input id="email" type="email" />
          </form>
        );
      }
      `,
    },
    {
      name: "Wrapped",
      code: `
      export default function Form() {
        return (
          <form>
            <label><input type="checkbox" /> 同意する</label>
            <label><span>国</span><select><option>日本</option></select></label>
          </form>
        );
      }
      `,
    },
    {
      name: "DynamicId",
      code: `
      export default function List({ items }: { items: { id: number; name: string }[] }) {
        return (
          <ul>
            {items.map((item) => (
              <li key={item.id}>
                <input id={\`item-\${item.id}\`} type="checkbox" />
                <label htmlFor={\`item-\${item.id}\`}>{item.name}</label>
              </li>
            ))}
          </ul>
        );
      }
      `,
    },
    {
      name: "ImageLabel",
      code: `
      export default function Volume() {
        return (
          <div>
            <label htmlFor="volume"><Image src="/speaker.png" alt="音量" /></label>
            <input id="volume" type="range" />
          </div>
        );
      }
      `,
    },
    {
      name: "LabelledBy",
      code: `
      export default function Memo() {
        return (
          <section>
            <h2 id="memo-title">メモ</h2>
            <textarea aria-labelledby="memo-title" />
          </section>
        );
      }
      `,
    },
    {
      name: "Ignored",
      code: `
      export default function Form({ token }: { token: string }) {
        return (
          <form>
            <input type="hidden" name="token" value={token} />
            <input type="submit" value="送信" />
            <input type="file" />
          </form>
        );
      }
      `,
    },
    {
      name: "Spread",
      code: `
      export default function Field(props: React.ComponentProps<"input">) {
        return (
          <div>
            <input {...props} />
          </div>
        );
      }
      `,
    },
    {
      name: "Component",
      code: `
      export default function Form() {
        return (
          <form>
            <FormField label="名前"><input type="text" /></FormField>
            <Label htmlFor="age">年齢</Label>
            <input id="age" type="number" />
          </form>
        );
      }
      `,
    },
    {
      name: "Root",
      code: `
      export default function Check({ onChange }: { onChange: () => void }) {
        return <input type="checkbox" onChange={onChange} />;
      }
      `,
    },
  ],
  invalid: [
    {
      name: "EmptyLabel",
      code: `
      export default function Menu() {
        return (
          <nav>
            <input
              id="drawer"
              type="checkbox"
            />
            <label htmlFor="drawer">
              <span></span>
            </label>
          </nav>
        );
      }
      `,
      errors: 1,
    },
    {
      name: "NoLabel",
      code: `
      export default function Player({ volume, onChange }: { volume: number; onChange: () => void }) {
        return (
          <div>
            <input type="range" min={0} max={100} value={volume} onChange={onChange}></input>
          </div>
        );
      }
      `,
      errors: 1,
    },
    {
      name: "EmptyWrapper",
      code: `
      export default function Switch() {
        return (
          <div>
            <label><input type="checkbox" /><span className="slider" /></label>
          </div>
        );
      }
      `,
      errors: 1,
    },
    {
      name: "EmptyAriaLabel",
      code: `
      export default function Form() {
        return (
          <form>
            <textarea aria-label="" />
            <select><option>日本</option></select>
          </form>
        );
      }
      `,
      errors: 2,
    },
    {
      name: "OtherLabel",
      code: `
      export default function Form() {
        return (
          <form>
            <label htmlFor="mail">メールアドレス</label>
            <input id="email" type="email" />
          </form>
        );
      }
      `,
      errors: 1,
    },
    {
      name: "DecorativeIcon",
      code: `
      export default function Search() {
        return (
          <div>
            <label htmlFor="q"><Image src="/search.png" alt="" /></label>
            <input id="q" type="search" />
          </div>
        );
      }
      `,
      errors: 1,
    },
  ],
});
