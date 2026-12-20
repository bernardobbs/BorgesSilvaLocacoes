import js from "@eslint/js";
import globals from "globals";
import reactHooks from "eslint-plugin-react-hooks";

import tseslint from "typescript-eslint";

export default tseslint.config(
  // "dist" era resquício de template Vite; o projeto é Next e nunca gerou
  // essa pasta. Sem ignorar .next/, rodar o lint depois de um build fazia o
  // eslint varrer a saída compilada — 296 ocorrências viravam 434.
  { ignores: [".next/", "out/", "build/", "coverage/", "next-env.d.ts"] },
  {
    extends: [js.configs.recommended, ...tseslint.configs.recommended],
    files: ["**/*.{ts,tsx}"],
    languageOptions: {
      ecmaVersion: 2020,
      globals: globals.browser,
    },
    plugins: {
      "react-hooks": reactHooks,
    },
    rules: {
      ...reactHooks.configs.recommended.rules,
      "@typescript-eslint/no-unused-vars": "off",
    },
  },
);
