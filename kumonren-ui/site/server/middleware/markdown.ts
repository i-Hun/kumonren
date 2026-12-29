import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { rawMarkdown } from '../../content/docs'

// `/docs/guide/install.md` is the document as Markdown, for `llms.txt`.
export default defineEventHandler((event) => {
  const { pathname } = getRequestURL(event)
  const docs = siteDocs()
  const doc = docs.find(({ path }) => pathname.endsWith(`${path}.md`))
  if (!doc) return
  const { repositoryRoot, public: site } = useRuntimeConfig()
  setHeader(event, 'content-type', 'text/markdown; charset=utf-8')
  return rawMarkdown(readFileSync(join(repositoryRoot, doc.file), 'utf8'), doc, docs, site.url)
})
