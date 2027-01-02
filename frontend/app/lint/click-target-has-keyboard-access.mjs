// Written by Claude after the fix of #176 (.github/workflows/recurrence.yml).
// 押すと動くのに、キーボードでは選べない要素（onClickだけのdivや画像、hrefのないリンク）を止める。
// キーボードで操作できるかをこのファイルだけでは決められないときは、違反にしない。

// onClickを付けても、Tabキーで止まるようにはならない要素。aとareaは、hrefがないときだけ当てはまる
const PLAIN_TAGS = new Set([
  "a", "area", "div", "span", "p", "ul", "ol", "li", "dl", "dt", "dd", "table", "thead", "tbody", "tr", "td", "th",
  "section", "article", "aside", "header", "footer", "nav", "main", "figure", "figcaption", "img", "picture",
  "svg", "g", "path", "circle", "rect", "h1", "h2", "h3", "h4", "h5", "h6", "strong", "em", "b", "i", "small",
  "mark", "code", "pre", "time", "address", "blockquote",
]);

const NATIVE_CONTROLS = new Set(["button", "input", "select", "textarea", "summary"]);

// 中にボタンやリンクを持つことが多い、自作やライブラリのコンポーネントの名前
const CONTROL_COMPONENT = /button|btn|link|input|field|select|checkbox|switch|radio/i;

// 受け取ったonClickを、そのままimgやsvgに付けるコンポーネントの読み込み元
const IMAGE_SOURCE = /^next\/(?:legacy\/)?image$|(?:^|\/)(?:Image|Img)(?:\.[jt]sx?)?$/;
const ICON_SOURCE = /^(?:react-icons|lucide-react|@heroicons\/react|@mui\/icons-material|@tabler\/icons-react|@radix-ui\/react-icons)(?:\/|$)/;

// 矢印キーで選ぶ部品の中身。Tabキーで止まるのは、外側の要素だけでよい
const COMPOSITE_ROLES = new Set([
  "option", "tab", "menuitem", "menuitemcheckbox", "menuitemradio", "treeitem", "gridcell", "row", "radio",
]);

const KEY_HANDLERS = ["onKeyDown", "onKeyUp", "onKeyPress"];

// これだけを呼ぶ処理は、操作ではない
const PASSIVE_CALLS = new Set(["stopPropagation", "stopImmediatePropagation", "preventDefault", "focus"]);

const DYNAMIC = Symbol("dynamic");

function unwrap(node) {
  let current = node;
  while (current) {
    if (["TSAsExpression", "TSNonNullExpression", "TSSatisfiesExpression", "ChainExpression"].includes(current.type)) {
      current = current.expression;
    } else if (current.type === "AwaitExpression" || (current.type === "UnaryExpression" && current.operator === "void")) {
      current = current.argument;
    } else {
      break;
    }
  }
  return current;
}

function isFunction(node) {
  return ["ArrowFunctionExpression", "FunctionExpression", "FunctionDeclaration"].includes(node.type);
}

// 中身が1つの式だけの関数なら、その式を返す
function getOnlyExpression(node) {
  if (node.body.type !== "BlockStatement") return unwrap(node.body);
  if (node.body.body.length !== 1) return undefined;
  const [statement] = node.body.body;
  if (statement.type === "ExpressionStatement") return unwrap(statement.expression);
  if (statement.type === "ReturnStatement" && statement.argument) return unwrap(statement.argument);
  return undefined;
}

function isPassive(node) {
  const expressions =
    node.body.type === "BlockStatement"
      ? node.body.body.map((statement) =>
          statement.type === "ExpressionStatement" ? unwrap(statement.expression) : undefined
        )
      : [unwrap(node.body)];
  return expressions.every((expression) => {
    if (expression?.type !== "CallExpression") return false;
    const callee = unwrap(expression.callee);
    return callee.type === "MemberExpression" && PASSIVE_CALLS.has(callee.property.name);
  });
}

function getAttribute(element, name) {
  return element.openingElement.attributes.find(
    (attribute) =>
      attribute.type === "JSXAttribute" &&
      attribute.name.type === "JSXIdentifier" &&
      attribute.name.name === name
  );
}

function hasSpread(element) {
  return element.openingElement.attributes.some((attribute) => attribute.type === "JSXSpreadAttribute");
}

// 属性がなければ undefined、実行するまで分からなければ DYNAMIC を返す
function getValue(attribute) {
  if (!attribute) return undefined;
  if (!attribute.value) return true;
  if (attribute.value.type === "Literal") return attribute.value.value;
  if (attribute.value.type !== "JSXExpressionContainer") return DYNAMIC;
  const expression = unwrap(attribute.value.expression);
  if (expression.type === "Literal") return expression.value;
  if (expression.type === "Identifier" && expression.name === "undefined") return undefined;
  if (
    expression.type === "UnaryExpression" &&
    expression.operator === "-" &&
    expression.argument.type === "Literal"
  ) {
    return -expression.argument.value;
  }
  return DYNAMIC;
}

function hasValue(element, name) {
  const value = getValue(getAttribute(element, name));
  return value !== undefined && value !== null && value !== false;
}

function getHandler(element) {
  const attribute = getAttribute(element, "onClick");
  if (!hasValue(element, "onClick") || attribute.value?.type !== "JSXExpressionContainer") return undefined;
  return unwrap(attribute.value.expression);
}

function getAncestors(element) {
  const ancestors = [];
  for (let node = element.parent; node; node = node.parent) {
    if (node.type === "JSXElement") ancestors.push(node);
  }
  return ancestors;
}

export default {
  meta: {
    type: "problem",
    docs: {
      description: "押すと動く部品を、キーボードでも選んで押せるようにする",
    },
    schema: [],
    messages: {
      clickOnly:
        "この<{{name}}>は押すと動きますが、Tabキーで止まらず、キーボードでは操作できません。処理をするものは<button type=\"button\" onClick={...}>に、ページを移るものはhrefのあるリンクにしてください。画像は<button>の中に入れ、onClickは<button>に付けてください。",
      linkWithoutHref:
        "この<{{name}}>にはhrefがなく、Tabキーで止まらないため、キーボードでは選べません。to=\"about\" なら href=\"#about\" のように、移動先をhrefにも書いてください。",
    },
  },

  create(context) {
    const sourceCode = context.sourceCode;
    const elements = [];
    const imported = new Map();
    const handlesKeys = /\bonKey(?:Down|Up|Press)\b|["']key(?:down|up|press)["']/.test(sourceCode.text);

    function addImports(node) {
      const source = String(node.source.value);
      const isScroll = source === "react-scroll" || source.startsWith("react-scroll/");
      for (const specifier of node.specifiers) {
        const isNamed = specifier.type === "ImportSpecifier";
        const original = isNamed ? (specifier.imported.name ?? specifier.imported.value) : undefined;
        const isDefault = specifier.type === "ImportDefaultSpecifier" || original === "default";
        if (isScroll) {
          if (original === "Link" || (isDefault && /\/Link(?:\.js)?$/.test(source))) {
            imported.set(specifier.local.name, "scrollLink");
          } else if (!isNamed) {
            imported.set(specifier.local.name, "scrollLibrary");
          }
        } else if (ICON_SOURCE.test(source) || (IMAGE_SOURCE.test(source) && (isDefault || original === "Image"))) {
          imported.set(specifier.local.name, "image");
        }
      }
    }

    // tag: HTMLの要素、image: 画像の部品、scrollLink: react-scrollのLink、component: 中身が分からない部品
    function classify(element) {
      const node = element.openingElement.name;
      const name = sourceCode.getText(node);
      if (node.type === "JSXIdentifier") {
        if (/^[a-z]/.test(name)) return { kind: "tag", name };
        return { kind: imported.get(name) ?? "component", name };
      }
      if (node.type === "JSXMemberExpression") {
        const last = node.property.name;
        if (last === "Link" && imported.get(sourceCode.getText(node.object)) === "scrollLibrary") {
          return { kind: "scrollLink", name };
        }
        // motion.div のように、HTMLの要素を包んだもの
        if (/^[a-z]/.test(last)) return { kind: "tag", name: last };
      }
      return { kind: "component", name };
    }

    // Tabキーで止まり、Enterキーなどで押せる部品か
    function isControl(element) {
      const { kind, name } = classify(element);
      if (kind === "scrollLink" || (kind === "tag" && (name === "a" || name === "area"))) {
        return hasSpread(element) || hasValue(element, "href");
      }
      if (kind === "tag") return NATIVE_CONTROLS.has(name) && getValue(getAttribute(element, "type")) !== "hidden";
      return kind === "component" && CONTROL_COMPONENT.test(name) && !/icon/i.test(name);
    }

    // 属性を足してキーボードで操作できるようにしているか、操作する部品ではないと示しているか
    function mayBeHandled(element) {
      if (hasSpread(element) || hasValue(element, "contentEditable")) return true;
      const role = getValue(getAttribute(element, "role"));
      if (role === "presentation" || role === "none") return true;
      const hidden = getValue(getAttribute(element, "aria-hidden"));
      if (hidden === true || hidden === "true") return true;
      if (COMPOSITE_ROLES.has(role) && handlesKeys) return true;
      if (!hasValue(element, "tabIndex")) return false;
      const tabIndex = getValue(getAttribute(element, "tabIndex"));
      if (tabIndex !== DYNAMIC && Number(tabIndex) < 0) return false;
      return [element, ...getAncestors(element)].some((node) => KEY_HANDLERS.some((name) => hasValue(node, name)));
    }

    function getDefinition(identifier) {
      for (let scope = sourceCode.getScope(identifier); scope; scope = scope.upper) {
        const variable = scope.set.get(identifier.name);
        if (!variable) continue;
        const definition = variable.defs[0];
        if (definition?.type === "FunctionName") return definition.node;
        if (definition?.type === "Variable" && definition.node.id.type === "Identifier") {
          return definition.node.init ?? undefined;
        }
        return undefined;
      }
      return undefined;
    }

    // 押したときに動く関数を、このファイルの中でたどる
    function getFunctions(expression, depth = 0) {
      const node = unwrap(expression);
      if (!node || depth > 4) return [];
      if (isFunction(node)) {
        const only = getOnlyExpression(node);
        const called =
          only?.type === "CallExpression" && only.callee.type === "Identifier"
            ? getFunctions(only.callee, depth + 1)
            : [];
        return called.length > 0 ? called : [node];
      }
      if (node.type === "ConditionalExpression") {
        return [...getFunctions(node.consequent, depth + 1), ...getFunctions(node.alternate, depth + 1)];
      }
      if (node.type === "LogicalExpression") return getFunctions(node.right, depth + 1);
      if (node.type === "CallExpression" && /(?:^|\.)use(?:Callback|Event|EffectEvent)$/.test(sourceCode.getText(node.callee))) {
        return getFunctions(node.arguments[0], depth + 1);
      }
      if (node.type === "Identifier") return getFunctions(getDefinition(node), depth + 1);
      return [];
    }

    // 同じ操作かを比べるための文字列。onClose と () => onClose() は同じになる
    function getAction(expression) {
      const node = unwrap(expression);
      let text;
      if (isFunction(node)) {
        const only = getOnlyExpression(node);
        const passesOwnParams =
          only?.type === "CallExpression" &&
          only.arguments.length > 0 &&
          only.arguments.every(
            (argument, index) =>
              argument.type === "Identifier" &&
              node.params[index]?.type === "Identifier" &&
              node.params[index].name === argument.name
          );
        text = passesOwnParams ? `${sourceCode.getText(only.callee)}()` : sourceCode.getText(only ?? node.body);
      } else if (node.type === "Identifier" || node.type === "MemberExpression") {
        text = `${sourceCode.getText(node)}()`;
      } else {
        text = sourceCode.getText(node);
      }
      return text.replace(/\s+/g, "").replace(/\?\.\(/g, "(");
    }

    // 同じ操作が、キーボードで押せる部品や、ほかのコンポーネントからもできるか
    function isAvailableElsewhere(element, action) {
      return elements.some(
        (other) =>
          other !== element &&
          (isControl(other) || classify(other).kind === "component") &&
          other.openingElement.attributes.some(
            (attribute) =>
              attribute.type === "JSXAttribute" &&
              /^on[A-Z]/.test(sourceCode.getText(attribute.name)) &&
              attribute.value?.type === "JSXExpressionContainer" &&
              getAction(attribute.value.expression) === action
          )
      );
    }

    function isPassiveHandler(handler) {
      const functions = getFunctions(handler);
      return functions.length > 0 && functions.every(isPassive);
    }

    // 外側を押して閉じる、モーダルやメニューの背景か
    function isBackdrop(element, action, inside) {
      if (classify(element).kind !== "tag" || classify(element).name === "span") return false;
      if (!/close|dismiss|hide|outside|backdrop|overlay/i.test(action) && !/^set\w*\((?:false|null|undefined)\)$/.test(action)) {
        return false;
      }
      const content = element.children.filter(
        (child) =>
          !(child.type === "JSXText" && child.value.trim() === "") &&
          !(child.type === "JSXExpressionContainer" && child.expression.type === "JSXEmptyExpression")
      );
      if (content.length === 0) return true;
      if (content.some((child) => child.type === "JSXText")) return false;
      if (
        content.some(
          (child) =>
            child.type === "JSXExpressionContainer" && /^(?:\w+\.)?children$/.test(sourceCode.getText(child.expression))
        )
      ) {
        return true;
      }
      return inside.some((child) => {
        const { kind, name } = classify(child);
        const role = getValue(getAttribute(child, "role"));
        if (role === "dialog" || role === "alertdialog" || name === "dialog" || isControl(child)) return true;
        if (kind === "component" && !/icon|image|img|svg/i.test(name)) return true;
        const handler = getHandler(child);
        return handler !== undefined && isPassiveHandler(handler);
      });
    }

    function isOperation(element, handler, inside) {
      const functions = getFunctions(handler);
      if (functions.length > 0 && functions.every(isPassive)) return false;
      // 押された場所を調べる処理は、背景を押したかの確認か、中の部品の処理をまとめたもの
      if (functions.some((node) => /\.target\b|\.contains\(/.test(sourceCode.getText(node)))) return false;
      const action = getAction(handler);
      return !isAvailableElsewhere(element, action) && !isBackdrop(element, action, inside);
    }

    function isUnreachable(element) {
      const { kind, name } = classify(element);
      if (kind !== "scrollLink" && kind !== "image" && !(kind === "tag" && PLAIN_TAGS.has(name))) return false;
      const handler = getHandler(element);
      if (kind !== "scrollLink" && !handler) return false;
      if (isControl(element) || mayBeHandled(element)) return false;
      // ボタンやリンクの中にあれば、外側の部品で選べる
      const isInsideControl = getAncestors(element).some(
        (node) => isControl(node) || classify(node).name === "label" || hasValue(node, "asChild")
      );
      if (isInsideControl) return false;
      const inside = elements.filter(
        (other) => other !== element && other.range[0] >= element.range[0] && other.range[1] <= element.range[1]
      );
      // 中のボタンをキーボードで押すと、外側のonClickも動く
      if (inside.some((child) => isControl(child) && !getHandler(child))) return false;
      return kind === "scrollLink" || isOperation(element, handler, inside);
    }

    return {
      ImportDeclaration: addImports,
      JSXElement(node) {
        elements.push(node);
      },
      "Program:exit"() {
        for (const element of elements) {
          if (!isUnreachable(element)) continue;
          context.report({
            node: element.openingElement,
            messageId: classify(element).kind === "scrollLink" ? "linkWithoutHref" : "clickOnly",
            data: { name: sourceCode.getText(element.openingElement.name) },
          });
        }
      },
    };
  },
};
