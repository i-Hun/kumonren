import { readFileSync } from 'node:fs'
import { join } from 'node:path'

export interface Operation {
  method: string
  path: string
  summary: string
}

/** What `docs/openapi.json` offers, by the first word of the path. */
export function readApi(root: string): { name: string; operations: Operation[] }[] {
  const { paths } = JSON.parse(readFileSync(join(root, 'docs/openapi.json'), 'utf8')) as {
    paths: Record<string, Record<string, { summary?: string }>>
  }
  const groups = new Map<string, Operation[]>()
  for (const [path, methods] of Object.entries(paths)) {
    const name = path.replace(/^\/(api\/)?(v1\/)?/, '').split('/')[0]!
    const operations = groups.get(name) ?? []
    for (const method of ['get', 'post', 'put', 'patch', 'delete'])
      if (methods[method])
        operations.push({
          method: method.toUpperCase(),
          path,
          summary: methods[method].summary ?? '',
        })
    groups.set(name, operations)
  }
  return [...groups]
    .map(([name, operations]) => ({ name, operations }))
    .sort((one, other) => one.name.localeCompare(other.name))
}
