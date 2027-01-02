// 読み上げソフトに伝わる名前のない入力部品（input・select・textarea）を止める。
// 名前があるかをこのファイルだけでは決められないときは、違反にしない。

const CONTROLS = new Set(["input", "select", "textarea"]);

// hidden は読み上げられない。submit・reset・button・image は value や alt など別の方法で名前が付く。
// file は、CSSで隠して別のボタンから開く書き方が多く、隠しているかをここでは見分けられない。
const IGNORED_TYPES = new Set(["hidden", "submit", "reset", "button", "image", "file"]);

// placeholder と title も、ほかに名前がなければブラウザが名前として使う
const NAMING_ATTRIBUTES = ["aria-label", "aria-labelledby", "title", "placeholder"];

// 中の入力部品に名前を付けることが多い、自作やライブラリのコンポーネントの名前
const LABELLING_COMPONENT = /label|field|control|item/i;

const DYNAMIC = Symbol("dynamic");

function getAttribute(element, name) {
  return element.openingElement.attributes.find(
    (attribute) =>
      attribute.type === "JSXAttribute" &&
      attribute.name.type === "JSXIdentifier" &&
      attribute.name.name === name
  );
}

function hasSpread(element) {
  return element.openingElement.attributes.some(
    (attribute) => attribute.type === "JSXSpreadAttribute"
  );
}

// 属性がなければ undefined、実行するまで分からなければ DYNAMIC を返す
function getValue(attribute) {
  if (!attribute) return undefined;
  if (!attribute.value) return true;
  if (attribute.value.type === "Literal") return attribute.value.value;
  if (attribute.value.type !== "JSXExpressionContainer") return DYNAMIC;
  const expression = attribute.value.expression;
  if (expression.type === "Literal") return expression.value;
  if (expression.type === "TemplateLiteral" && expression.expressions.length === 0) {
    return expression.quasis[0].value.cooked;
  }
  return DYNAMIC;
}

function mayHaveText(element, attributeName) {
  const value = getValue(getAttribute(element, attributeName));
  return value === DYNAMIC || (typeof value === "string" && value.trim() !== "");
}

function isHidden(element) {
  return ["aria-hidden", "hidden"].some((name) => {
    const value = getValue(getAttribute(element, name));
    return value !== undefined && value !== false && value !== "false";
  });
}

export default {
  meta: {
    type: "problem",
    docs: {
      description: "入力部品に、読み上げソフトに伝わる名前を付ける",
    },
    schema: [],
    messages: {
      missingName:
        "この<{{name}}>には名前がなく、読み上げソフトを使う人に何の入力か伝わりません。aria-label=\"音量\" のように名前を付けるか、文字の入った<label>で囲むか、htmlForとidで結び付けてください。中が空のlabelは名前になりません。",
    },
  },

  create(context) {
    const sourceCode = context.sourceCode;
    const controls = [];
    const labels = [];

    function getName(element) {
      return sourceCode.getText(element.openingElement.name);
    }

    function isComponent(element) {
      const name = getName(element);
      return /^[A-Z]/.test(name) || name.includes(".");
    }

    // id と htmlFor を比べるための文字列。式は、書き方が同じなら同じものとみなす
    function getKey(attribute) {
      const value = getValue(attribute);
      if (value === undefined) return undefined;
      if (value !== DYNAMIC) return `static:${String(value)}`;
      const node = attribute.value.expression ?? attribute.value;
      return `dynamic:${sourceCode.getText(node)}`;
    }

    // label の中身が、control の名前になる文字を持ちうるか
    function mayGiveName(node, control) {
      if (node === control) return false;
      switch (node.type) {
        case "JSXText":
          return node.value.trim() !== "";
        case "JSXExpressionContainer": {
          const expression = node.expression;
          if (expression.type === "JSXEmptyExpression") return false;
          if (expression.type === "Literal") {
            return (
              typeof expression.value === "number" ||
              (typeof expression.value === "string" && expression.value.trim() !== "")
            );
          }
          return true;
        }
        case "JSXFragment":
          return node.children.some((child) => mayGiveName(child, control));
        case "JSXElement": {
          const hidden = getValue(getAttribute(node, "aria-hidden"));
          if (hidden === true || hidden === "true") return false;
          if (hasSpread(node) || getAttribute(node, "dangerouslySetInnerHTML")) return true;
          if (["aria-label", "aria-labelledby", "title", "alt"].some((name) => mayHaveText(node, name))) {
            return true;
          }
          // コンポーネントが何を表示するかは分からない。alt が空なら、飾りの画像とみなす
          if (isComponent(node) && !getAttribute(node, "alt")) return true;
          return node.children.some((child) => mayGiveName(child, control));
        }
        default:
          return true;
      }
    }

    function mayBeNamedByAncestor(control) {
      let hasJsxAncestor = false;
      for (let node = control.parent; node; node = node.parent) {
        if (node.type === "JSXFragment") hasJsxAncestor = true;
        if (node.type !== "JSXElement") continue;
        hasJsxAncestor = true;
        if (isHidden(node)) return true;
        if (getName(node) === "label" && mayGiveName(node, control)) return true;
        if (
          isComponent(node) &&
          (LABELLING_COMPONENT.test(getName(node)) || getAttribute(node, "label"))
        ) {
          return true;
        }
      }
      // 入力部品だけを返すコンポーネントは、使う側が label で囲むかもしれない
      return !hasJsxAncestor;
    }

    function mayBeNamedById(control) {
      const id = getAttribute(control, "id");
      const key = getKey(id);
      if (key === undefined) return false;
      const matched = labels.filter((label) => getKey(getAttribute(label, "htmlFor")) === key);
      // id を外から受け取っているなら、label は別のファイルにあるかもしれない
      if (matched.length === 0) return getValue(id) === DYNAMIC;
      return matched.some((label) => mayGiveName(label, control));
    }

    function mayHaveName(control) {
      if (hasSpread(control) || isHidden(control)) return true;
      if (getName(control) === "input") {
        const type = getValue(getAttribute(control, "type"));
        if (type === DYNAMIC) return true;
        if (typeof type === "string" && IGNORED_TYPES.has(type.toLowerCase())) return true;
      }
      return (
        NAMING_ATTRIBUTES.some((name) => mayHaveText(control, name)) ||
        mayBeNamedByAncestor(control) ||
        mayBeNamedById(control)
      );
    }

    return {
      JSXElement(node) {
        if (CONTROLS.has(getName(node))) controls.push(node);
        if (getAttribute(node, "htmlFor")) labels.push(node);
      },
      "Program:exit"() {
        for (const control of controls) {
          if (mayHaveName(control)) continue;
          const opening = control.openingElement;
          context.report({
            // aria-label を書き足す場所（最後の属性）を指す
            node: opening.attributes.at(-1) ?? opening,
            messageId: "missingName",
            data: { name: getName(control) },
          });
        }
      },
    };
  },
};
