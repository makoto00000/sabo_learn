import { defineConfig, globalIgnores } from "eslint/config";
import nextVitals from "eslint-config-next/core-web-vitals";

export default defineConfig([
  ...nextVitals,
  {
    // Rules that eslint-config-next 16 added. The code was written before them; remove a line after fixing what it finds.
    rules: {
      "react-hooks/immutability": "off",
      "react-hooks/preserve-manual-memoization": "off",
      "react-hooks/refs": "off",
      "react-hooks/set-state-in-effect": "off",
    },
  },
  globalIgnores([".next/**", ".open-next/**", ".wrangler/**", "dist/**", "public/**", "playwright-report/**", "test-results/**", "next-env.d.ts"]),
]);
