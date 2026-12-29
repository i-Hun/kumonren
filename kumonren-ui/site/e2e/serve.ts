import { createReadStream, existsSync, statSync } from 'node:fs'
import { createServer } from 'node:http'
import { extname, join, normalize } from 'node:path'
import { fileURLToPath } from 'node:url'

// The built site as GitHub Pages gives it: below the path of the project, with
// `404.html` for what is missing.
const base = '/kumonren'
const root = fileURLToPath(new URL('../../.data/site/output/public', import.meta.url))
const types: Record<string, string> = {
  '.css': 'text/css',
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript',
  '.json': 'application/json',
  '.png': 'image/png',
  '.md': 'text/markdown; charset=utf-8',
  '.txt': 'text/plain; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.woff2': 'font/woff2',
}

/** GitHub Pages sends the address of a directory on to the one with a slash. */
function redirect(url: string): string | undefined {
  const { pathname, search } = new URL(url, 'http://site')
  const directory = join(root, normalize(pathname.slice(base.length)), 'index.html')
  return !pathname.endsWith('/') && existsSync(directory) ? `${pathname}/${search}` : undefined
}

function find(url: string): string | undefined {
  const path = decodeURIComponent(new URL(url, 'http://site').pathname)
  if (!path.startsWith(`${base}/`)) return
  const file = join(root, normalize(path.slice(base.length)))
  return [file, join(file, 'index.html')].find(
    (name) => existsSync(name) && statSync(name).isFile(),
  )
}

createServer((request, response) => {
  const url = request.url ?? '/'
  const location = redirect(url)
  if (location) return response.writeHead(301, { location }).end()
  const file = find(url)
  const name = file ?? join(root, '404.html')
  response.writeHead(file ? 200 : 404, {
    'content-type': types[extname(name)] ?? 'application/octet-stream',
  })
  createReadStream(name).pipe(response)
}).listen(Number(process.env.PORT), '127.0.0.1')
