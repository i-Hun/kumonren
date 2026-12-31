import { readFileSync } from 'node:fs'
import { join, posix } from 'node:path'
import { Marked } from 'marked'

/** One Markdown file of `docs/` as a page of the site. */
export interface Doc {
  /** Below the base of the site, without a slash at the end. */
  path: string
  /** In the repository. */
  file: string
  title: string
  html: string
  headings: { id: string; text: string }[]
  sections: Section[]
}

/** The text under one heading, for the search. */
export interface Section {
  id: string
  heading: string
  text: string
}

export interface Link {
  path: string
  title: string
}

const repository = 'https://github.com/i-Hun/kumonren'

// Build routes, search and raw Markdown from this list, not directory contents.
const publicFiles = [
  'docs/ARCHITECTURE.md',
  'docs/BACKUP.md',
  'docs/CODE.md',
  'docs/guide/README.md',
  'docs/guide/approvals.md',
  'docs/guide/browser.md',
  'docs/guide/chatgpt-plan.md',
  'docs/guide/checkpoints.md',
  'docs/guide/documents.md',
  'docs/guide/import.md',
  'docs/guide/install.md',
  'docs/guide/local-project.md',
  'docs/guide/machines.md',
  'docs/guide/memory.md',
  'docs/guide/object-storage.md',
  'docs/guide/operator.md',
  'docs/guide/person.md',
  'docs/guide/personal-review.md',
  'docs/guide/plugins.md',
  'docs/guide/quarantine.md',
  'docs/guide/release.md',
  'docs/guide/replicas.md',
  'docs/guide/result-check.md',
  'docs/guide/skill-curator.md',
  'docs/guide/ssh-sandbox.md',
  'docs/guide/stalled-turns.md',
  'docs/guide/task-change.md',
  'docs/guide/task-evidence.md',
  'docs/guide/trace-export.md',
  'docs/guide/web-search.md',
  'docs/guide/wiki-sources.md',
]

/** The guide is the start of the documentation, any other README that of its directory. */
export function pathOf(file: string): string {
  if (file === 'docs/guide/README.md') return '/docs'
  return `/${file
    .replace(/\.md$/, '')
    .replace(/\/README$/, '')
    .toLowerCase()}`
}

/** The anchor that GitHub gives a heading; `scripts/link_check.py` knows the same rule. */
export function slug(heading: string): string {
  return heading
    .trim()
    .toLowerCase()
    .replace(/[`*_]/g, '')
    .replace(/[^\p{L}\p{N}_\s-]/gu, '')
    .replaceAll(' ', '-')
}

const plain = (html: string) =>
  html
    .replace(/<[^>]+>/g, ' ')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&amp;', '&')
    .replace(/\s+/g, ' ')
    .trim()

/** Where a link of `file` leads: to a page of the site or to the repository. */
export function target(href: string, file: string, files: Set<string>, base: string): string {
  if (/^([a-z][a-z0-9+.-]*:|#)/i.test(href)) return href
  const [name = '', anchor] = href.split('#')
  const linked = posix.join(posix.dirname(file), decodeURIComponent(name)).replace(/\/$/, '')
  const hash = anchor ? `#${anchor}` : ''
  const page = [linked, `${linked}/README.md`].find((one) => files.has(one))
  return page
    ? `${base.replace(/\/$/, '')}${pathOf(page)}/${hash}`
    : `${repository}/blob/main/${linked}${hash}`
}

function read(root: string, file: string, files: Set<string>, base: string): Doc {
  const seen = new Map<string, number>()
  const headings: Doc['headings'] = []
  const sections: Section[] = []
  let title = file
  const marked = new Marked({
    renderer: {
      heading({ tokens, depth }) {
        const html = this.parser.parseInline(tokens)
        const text = plain(html)
        const name = slug(text)
        const count = seen.get(name) ?? 0
        seen.set(name, count + 1)
        const id = count ? `${name}-${count}` : name
        if (depth === 1) title = text
        if (depth === 2) headings.push({ id, text })
        return `<h${depth} id="${id}">${html}</h${depth}>\n`
      },
      // A wide table scrolls by itself, not the page.
      table(token) {
        const cell = (one: (typeof token.header)[number], tag: string) =>
          `<${tag}>${this.parser.parseInline(one.tokens)}</${tag}>`
        const row = (cells: typeof token.header, tag: string) =>
          `<tr>${cells.map((one) => cell(one, tag)).join('')}</tr>`
        const body = token.rows.map((cells) => row(cells, 'td')).join('')
        return `<div class="wide" tabindex="0"><table><thead>${row(token.header, 'th')}</thead><tbody>${body}</tbody></table></div>\n`
      },
    },
    walkTokens(token) {
      if (token.type === 'link') token.href = target(token.href, file, files, base)
    },
  })
  const html = marked
    .parse(readFileSync(join(root, file), 'utf8'), { async: false })
    .replaceAll('<pre>', '<pre tabindex="0">')
  for (const part of html.split(/(?=<h[1-6] id=)/)) {
    const [, id = '', heading = '', text = ''] =
      /^<h[1-6] id="([^"]*)">(.*?)<\/h[1-6]>(.*)$/s.exec(part) ?? []
    if (heading) sections.push({ id, heading: plain(heading), text: plain(text) })
  }
  return { path: pathOf(file), file, title, html, headings, sections }
}

/** The public documents of the repository at `root`, for a site at `base`. */
export function readDocs(root: string, base: string): Doc[] {
  const known = new Set(publicFiles)
  return publicFiles.map((file) => read(root, file, known, base))
}

/**
 * The Markdown of a document for readers other than a browser. Its links to other
 * files lead to their address, because the site has other names for them. Code stays.
 */
export function rawMarkdown(text: string, doc: Doc, docs: Doc[], url: string): string {
  const files = new Set(docs.map(({ file }) => file))
  const address = (href: string) =>
    target(href, doc.file, files, url).replace(/^(.*)\/(#.*)?$/, (all, page, anchor = '') =>
      page.startsWith(`${url}/docs`) ? `${page}.md${anchor}` : all,
    )
  return text
    .split(/(^(`{3,}|~{3,})[^]*?^\2)/m)
    .map((part, i) =>
      i % 3 === 0 ? part.replace(/\]\(([^()\s]+)\)/g, (_, href) => `](${address(href)})`) : part,
    )
    .filter((_, i) => i % 3 !== 2)
    .join('')
}

/** The menu: the guide in the order of its README, then the documents of the project. */
export function menu(docs: Doc[]): { name: string; links: Link[] }[] {
  const guide = docs.find(({ path }) => path === '/docs')!
  const link = ({ path, title }: Doc): Link => ({ path, title })
  const place = ({ path }: Doc) => {
    const at = guide.html.indexOf(`${path}/"`)
    return at < 0 ? Infinity : at
  }
  const within = (test: RegExp) => docs.filter(({ file }) => test.test(file))
  const order = (one: Doc, other: Doc) =>
    place(one) === place(other) ? 0 : place(one) < place(other) ? -1 : 1
  return [
    {
      name: 'Guide',
      links: within(/^docs\/guide\/(?!README\.md$)/)
        .sort(order)
        .map(link),
    },
    {
      name: 'Project',
      links: [...within(/^docs\/[^/]+\.md$/).map(link), { path: '/docs/api', title: 'API' }],
    },
  ]
}

/** For language models: https://llmstxt.org. The links lead to the Markdown itself. */
export function llms(docs: Doc[], url: string): string {
  const line = ({ path, title }: Link) => `- [${title}](${url}${path}.md)`
  const groups = menu(docs).map(({ name, links }) => {
    const pages = links.filter(({ path }) => docs.some((doc) => doc.path === path))
    return `## ${name}\n\n${pages.map(line).join('\n')}`
  })
  return `# Kumonren

> An open-source agent harness for companies, written in Gleam. Every person gets an agent, teams get shared agents, and the company controls rights, spending and actions. It runs on the company's own servers.

- [Start of the guide](${url}/docs.md)
- [OpenAPI description of the hub](${url}/openapi.json)

${groups.join('\n\n')}
`
}
