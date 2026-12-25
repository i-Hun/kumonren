export default defineNuxtConfig({
  compatibilityDate: '2026-10-19',
  devtools: { enabled: false },
  // A static application: the hub delivers `.output/public` with a strict content
  // security policy. No inline style and no inline script that it cannot hash.
  ssr: false,
  modules: ['@nuxt/eslint', '@nuxt/ui', '@nuxt/icon', '@pinia/nuxt'],
  css: ['~/assets/css/main.css'],
  app: {
    // The hub keeps its own pages at `/` until this interface replaces them.
    baseURL: '/app/',
    head: {
      title: 'Kumonren',
      htmlAttrs: { lang: 'en' },
      // Without it the browser asks the hub for `/favicon.ico`, which it has not.
      link: [{ rel: 'icon', href: 'data:,' }],
    },
  },
  // `@nuxt/fonts` would fetch fonts from other origins.
  ui: { fonts: false },
  // The colors of Nuxt UI belong here and not in `app/app.config.ts`: Nuxt reads
  // that file at run time, too late for the CSS of `modules/static-ui-colors`.
  appConfig: {
    ui: { colors: { primary: 'green', neutral: 'slate' } },
  },
  // Its default puts a `<style>` element into the page when the theme changes.
  colorMode: { disableTransition: false },
  icon: {
    // Icons come only from the local `lucide` package, inside the bundle, drawn as
    // SVG: the CSS mode writes `<style>` elements and the providers call the network.
    mode: 'svg',
    provider: 'none',
    fallbackToApi: false,
    serverBundle: false,
    clientBundle: { scan: true },
  },
  features: { inlineStyles: false },
  experimental: {
    appManifest: false,
    entryImportMap: false,
  },
  // How native `tsc` reads `.vue` files (`pnpm typecheck`).
  typescript: {
    tsConfig: {
      // The key is not yet in the types of Nuxt.
      ...({
        contentMappers: [
          {
            package: '@vue/content-mapper',
            extensions: ['.vue'],
            include: ['../app/**/*', '../tests/**/*'],
          },
        ],
      } as object),
    },
  },
})
