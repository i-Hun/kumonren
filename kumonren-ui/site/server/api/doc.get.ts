export default defineEventHandler((event) => {
  const path = String(getQuery(event).path)
  const doc = siteDocs().find((one) => one.path === path)
  if (!doc) throw createError({ statusCode: 404, statusMessage: 'No such page' })
  const { file, title, headings, sections } = doc
  // The page writes the title itself, above the list of headings.
  const html = doc.html.replace(/^\s*<h1.*?<\/h1>/s, '')
  return { file, title, id: sections[0]?.id, html, headings }
})
