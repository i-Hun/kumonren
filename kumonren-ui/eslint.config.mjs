import withNuxt from './.nuxt/eslint.config.mjs'

export default withNuxt(
  // Generated from docs/openapi.json.
  { ignores: ['app/types/api.d.ts'] },
  {
    files: ['**/*.{ts,mjs,vue}'],
    rules: {
      // The limit of docs/CODE.md for a file.
      'max-lines': ['error', 400],
    },
  },
  {
    files: ['app/**/*.vue', 'site/app/**/*.vue'],
    rules: {
      'vue/multi-word-component-names': 'off',
      // Prettier owns the layout of templates.
      'vue/html-self-closing': 'off',
    },
  },
)
