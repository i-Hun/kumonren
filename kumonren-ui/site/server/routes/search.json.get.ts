// What the search page reads: every section of every document.
export default defineEventHandler(() =>
  siteDocs().flatMap(({ path, title, sections }) =>
    sections.map(({ id, heading, text }) => ({ id: `${path}/#${id}`, title, heading, text })),
  ),
)
