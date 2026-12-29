import { readDocs, type Doc } from '../../content/docs'

let docs: Doc[] | undefined

/** The documents, read once for a build. */
export function siteDocs(): Doc[] {
  const { app, repositoryRoot } = useRuntimeConfig()
  docs ??= readDocs(repositoryRoot, app.baseURL)
  return docs
}
