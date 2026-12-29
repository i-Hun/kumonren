import { readFileSync } from 'node:fs'
import { join } from 'node:path'

export default defineEventHandler((event) => {
  setHeader(event, 'content-type', 'application/json')
  return readFileSync(join(useRuntimeConfig().repositoryRoot, 'docs/openapi.json'), 'utf8')
})
