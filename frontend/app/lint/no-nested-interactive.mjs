// Written by Claude after the fix of #173 (.github/workflows/recurrence.yml).
// ボタンやリンクの中に、別の押せる部品（リンク、ボタン、入力部品）を入れ子にした書き方を止める。
// 何が表示されるかをこのファイルだけでは決められないときは、違反にしない。

// ここから読み込んだ Link は、to や href が見えなくてもリンクとみなす
const LINK_SOURCES = new Set([
  "@tanstack/react-router",
  "react-router",
  "react-router-dom",
  "react-router-hash-link",
  "next/link",
  "react-scroll",
]);

// 表示する要素を差し替える属性。これがあるコンポーネントは、何になるか分からない
const POLYMORPHIC = ["asChild", "as", "forwardedAs", "component", "render", "legacyBehavior", "passHref"];

// 中身を別の場所に表示することが多いコンポーネント
const OVERLAY = /Portal|Modal|Dialog|Popover|Popup|Drawer|Sheet|TooltipContent|Menu|Dropdown|Overlay|Toast/;

// 名前が Button で終わっても、ボタンとほかの部品を並べるなど、全体が1つのボタンとは限らないもの
const NOT_ONE_BUTTON = /(With|Split|Group|Radio)\w*Button$/;

const PASS_THROUGH = new Set([
  "JSXFragment",
  "JSXExpressionContainer",
  "LogicalExpression",
  "ConditionalExpression",
  "ArrayExpression",
  "ChainExpression",
  "TSAsExpression",
  "TSNonNullExpression",
  "TSSatisfiesExpression",
]);

const CALLBACK_CALLS = new Set(["map", "flatMap", "useMemo"]);

function getAttribute(element, name) {
  return element.openingElement.attributes.find(
    (attribute) => attribute.type === "JSXAttribute" && attribute.name.name === name
  );
}

function hasAny(element, names) {
  return names.some((name) => getAttribute(element, name) !== undefined);
}

function getText(element, name) {
  const value = getAttribute(element, name)?.value;
  const literal = value?.type === "JSXExpressionContainer" ? value.expression : value;
  return literal?.type === "Literal" && typeof literal.value === "string" ? literal.value : undefined;
}

function isFunction(node) {
  return (
    node?.type === "ArrowFunctionExpression" ||
    node?.type === "FunctionExpression" ||
    node?.type === "FunctionDeclaration"
  );
}

// memo(...) や forwardRef(...) に包まれた関数も取り出す
function unwrapFunction(node) {
  let current = node;
  while (current?.type === "CallExpression") current = current.arguments[0];
  return isFunction(current) ? current : null;
}

function getRoot(fn) {
  let root = fn.body;
  if (root.type === "BlockStatement") {
    const last = root.body.at(-1);
    root = last?.type === "ReturnStatement" ? last.argument : null;
  }
  return root?.type === "JSXElement" ? root : null;
}

export default {
  meta: {
    type: "problem",
    docs: {
      description: "ボタンやリンクの中に、別の押せる部品を入れない",
    },
    schema: [],
    messages: {
      nested:
        "<{{outer}}>の中に<{{inner}}>が入っています。押せる部品を重ねると、Tabキーで両方に止まり、外側を選んでEnterを押しても内側の処理が動きません。画面を移動するだけなら<Link>か<a>だけにして、classNameもそこに付けてください。処理を動かすなら<button>だけにして、onClickを付けてください。両方が要るときは、重ねずに横に並べてください。",
    },
  },

  create(context) {
    const sourceCode = context.sourceCode;
    const imports = new Map();
    const definitions = new Map();

    for (const statement of sourceCode.ast.body) {
      if (statement.type === "ImportDeclaration") {
        for (const specifier of statement.specifiers) {
          const imported =
            specifier.type === "ImportSpecifier" && specifier.imported.name !== "default"
              ? specifier.imported.name
              : undefined;
          imports.set(specifier.local.name, {
            source: String(statement.source.value),
            name: imported ?? specifier.local.name,
          });
        }
        continue;
      }
      const declaration =
        statement.type === "ExportNamedDeclaration" || statement.type === "ExportDefaultDeclaration"
          ? statement.declaration
          : statement;
      if (!declaration) continue;
      if (declaration.type === "FunctionDeclaration" && declaration.id) {
        definitions.set(declaration.id.name, declaration);
      } else if (declaration.type === "ClassDeclaration" && declaration.id) {
        definitions.set(declaration.id.name, null);
      } else if (declaration.type === "VariableDeclaration") {
        for (const { id, init } of declaration.declarations) {
          if (id.type === "Identifier") definitions.set(id.name, unwrapFunction(init));
        }
      }
    }

    function getTag(element) {
      return sourceCode.getText(element.openingElement.name);
    }

    function classifyNative(element, name) {
      if (name === "button") return "button";
      if (name === "a" && hasAny(element, ["href", "onClick"])) return "link";
      if (name === "select" || name === "textarea") return "control";
      if (name === "input") {
        return getText(element, "type")?.toLowerCase() === "hidden" ? null : "control";
      }
      const role = getText(element, "role");
      return role === "button" || role === "link" ? role : null;
    }

    // 押せる部品なら "button"、"link"、"control" のどれか、違うか分からなければ null を返す
    function classify(element, depth = 0) {
      const tag = element.openingElement.name;
      if (tag.type === "JSXNamespacedName") return null;
      const isMember = tag.type === "JSXMemberExpression";
      const name = isMember ? tag.property.name : tag.name;
      if (/^[a-z]/.test(name)) return classifyNative(element, name);

      if (hasAny(element, POLYMORPHIC)) return null;
      if (!isMember && definitions.has(name)) {
        const fn = definitions.get(name);
        const root = fn && depth < 3 ? getRoot(fn) : null;
        return root ? classify(root, depth + 1) : null;
      }

      const from = isMember ? undefined : imports.get(name);
      const original = from?.name ?? name;
      if (/Link$/.test(original) || /Link$/.test(name)) {
        // 同じ名前のアイコンもあるので、行き先があるものだけをリンクとみなす
        if (from && LINK_SOURCES.has(from.source)) return "link";
        return hasAny(element, ["to", "href"]) ? "link" : null;
      }
      if (/Button$/.test(original) && !NOT_ONE_BUTTON.test(original)) {
        return from && /icon|lucide/i.test(from.source) ? null : "button";
      }
      return null;
    }

    function getReferences(declaration, name) {
      const variable = sourceCode
        .getDeclaredVariables(declaration)
        .find((candidate) => candidate.name === name);
      return (variable?.references ?? [])
        .filter((reference) => reference.isRead())
        .map((reference) => reference.identifier);
    }

    function firstOuter(nodes, kind, visited) {
      for (const node of nodes) {
        const outer = findOuter(node, kind, visited);
        if (outer) return outer;
      }
      return null;
    }

    // node が表示される場所を外側へたどり、それを囲むボタンかリンクを返す
    function findOuter(start, kind, visited) {
      let node = start;
      while (node.parent) {
        if (visited.has(node)) return null;
        visited.add(node);
        const parent = node.parent;

        if (parent.type === "JSXElement") {
          const outer = classify(parent);
          const isComponent = !/^[a-z]+$/.test(getTag(parent));
          // 自作のボタンは、入力部品を包むlabelでできていることがある
          if ((outer === "button" || outer === "link") && !(isComponent && kind === "control")) {
            return parent;
          }
          if (isComponent && OVERLAY.test(getTag(parent))) return null;
          node = parent;
        } else if (PASS_THROUGH.has(parent.type)) {
          node = parent;
        } else if (parent.type === "VariableDeclarator") {
          // 変数に入れてから表示する書き方
          if (parent.id.type !== "Identifier") return null;
          return firstOuter(getReferences(parent, parent.id.name), kind, visited);
        } else if (parent.type === "ReturnStatement" || (isFunction(parent) && parent.body === node)) {
          let fn = parent;
          while (fn && !isFunction(fn)) fn = fn.parent;
          if (!fn) return null;
          const user = fn.parent;
          if (user.type === "JSXExpressionContainer") {
            node = fn;
          } else if (user.type === "CallExpression" && user.arguments[0] === fn) {
            const callee = user.callee;
            const called = callee.type === "MemberExpression" ? callee.property.name : callee.name;
            if (!CALLBACK_CALLS.has(called)) return null;
            node = user;
          } else {
            // renderLink() のように、関数を呼んで表示する書き方
            const declaration = fn.type === "FunctionDeclaration" ? fn : user;
            if (declaration !== fn && declaration.type !== "VariableDeclarator") return null;
            if (declaration.id?.type !== "Identifier") return null;
            const calls = getReferences(declaration, declaration.id.name)
              .filter((id) => id.parent?.type === "CallExpression" && id.parent.callee === id)
              .map((id) => id.parent);
            return firstOuter(calls, kind, visited);
          }
        } else {
          return null;
        }
      }
      return null;
    }

    return {
      JSXElement(node) {
        const kind = classify(node);
        if (!kind) return;
        const outer = findOuter(node, kind, new Set());
        if (!outer) return;
        context.report({
          node: node.openingElement,
          messageId: "nested",
          data: { outer: getTag(outer), inner: getTag(node) },
        });
      },
    };
  },
};
