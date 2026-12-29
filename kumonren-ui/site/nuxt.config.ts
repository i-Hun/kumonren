import { fileURLToPath } from 'node:url'
import { readDocs } from './content/docs'

const base = '/kumonren/'
const path = (relative: string) => fileURLToPath(new URL(relative, import.meta.url))

// The public site on GitHub Pages: static files, no hub behind them. It takes its
// packages from `kumonren-ui`, but shares no code with the web UI except the mark.
const docs = readDocs(path('../..'), base).map((doc) => doc.path)

export default defineNuxtConfig({
  compatibilityDate: '2026-10-19',
  devtools: { enabled: false },
  // Outside `.nuxt` and `.output`, which a build of the web UI clears.
  buildDir: path('../.data/site/nuxt'),
  nitro: {
    output: { dir: path('../.data/site/output') },
    publicAssets: [
      { dir: path('../public'), baseURL: '/' },
      // The cover is the preview picture of links to the site.
      { dir: path('../../docs/brand'), baseURL: '/brand' },
      // What `pnpm site:screens` took. A build without them works, the tests do not.
      { dir: path('../.data/site/screens'), baseURL: '/pictures' },
    ],
    prerender: {
      failOnError: true,
      routes: [
        '/',
        '/screens',
        '/gallery',
        '/changelog',
        '/docs/api',
        '/docs/search',
        '/llms.txt',
        '/openapi.json',
        '/search.json',
        ...docs,
        ...docs.map((one) => `${one}.md`),
      ],
    },
  },
  runtimeConfig: {
    // Read while the pages are written; nothing runs after that.
    repositoryRoot: path('../..'),
    public: { url: 'https://i-hun.github.io/kumonren' },
  },
  css: ['~/assets/css/base.css'],
  app: {
    baseURL: base,
    head: {
      htmlAttrs: { lang: 'en' },
      link: (['light', 'dark'] as const).map((scheme) => ({
        rel: 'icon' as const,
        type: 'image/svg+xml',
        href: `${base}icon-${scheme === 'light' ? 'black' : 'white'}.svg`,
        media: `(prefers-color-scheme: ${scheme})`,
      })),
    },
  },
  experimental: {
    // GitHub Pages redirects the address of a directory without its slash.
    defaults: {
      nuxtLink: { trailingSlash: 'append', prefetchOn: { visibility: false, interaction: true } },
    },
  },
})
