import a11y from "eslint-plugin-jsx-a11y";
import react from "eslint-plugin-react";
import hooks from "eslint-plugin-react-hooks";
import { defineConfig, globalIgnores } from "eslint/config";
import globals from "globals";
import typescript from "typescript-eslint";
import formControlHasName from "./lint/form-control-has-name.mjs";

// The rules that eslint-config-next had, without those about Next.js
export default defineConfig([
  {
    files: ["**/*.{js,mjs,ts,tsx}"],
    extends: [react.configs.flat.recommended, react.configs.flat["jsx-runtime"], hooks.configs.flat.recommended],
    plugins: { "jsx-a11y": a11y },
    languageOptions: { parser: typescript.parser, globals: { ...globals.browser, ...globals.node } },
    settings: { react: { version: "detect" } },
    rules: {
      "react/no-unknown-property": "off",
      "react/prop-types": "off",
      "react/jsx-no-target-blank": "off",
      "jsx-a11y/alt-text": ["warn", { elements: ["img"], img: ["Image"] }],
      "jsx-a11y/aria-props": "warn",
      "jsx-a11y/aria-proptypes": "warn",
      "jsx-a11y/aria-unsupported-elements": "warn",
      "jsx-a11y/role-has-required-aria-props": "warn",
      "jsx-a11y/role-supports-aria-props": "warn",
      // The code was written before these. Remove a line after fixing what it finds.
      "react-hooks/immutability": "off",
      "react-hooks/preserve-manual-memoization": "off",
      "react-hooks/refs": "off",
      "react-hooks/set-state-in-effect": "off",
    },
  },
  // Made from mistakes that were fixed once. docs/harness-log.md says from which.
  {
    files: ["src/**/*.tsx"],
    plugins: { local: { rules: { "form-control-has-name": formControlHasName } } },
    rules: { "local/form-control-has-name": "error" },
  },
  globalIgnores(["dist/**", "public/**", "playwright-report/**", "test-results/**"]),
]);
