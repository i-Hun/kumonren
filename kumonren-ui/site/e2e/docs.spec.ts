import { cpSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import AxeBuilder from '@axe-core/playwright'
import { expect, test } from '@playwright/test'
import { readDocs } from '../content/docs'

const pages = ['docs/', 'docs/guide/install/', 'docs/api/', 'gallery/', 'screens/', 'changelog/']

for (const path of pages)
  test(`${path} opens without errors, sideways scrolling or accessibility violations`, async ({
    page,
  }) => {
    const problems: string[] = []
    page.on('console', (message) => {
      if (['error', 'warning'].includes(message.type())) problems.push(message.text())
    })
    page.on('pageerror', (error) => problems.push(error.message))
    page.on('response', (response) => {
      if (response.status() >= 400) problems.push(`${response.status()} ${response.url()}`)
    })
    await page.goto(path, { waitUntil: 'networkidle' })
    expect(problems).toEqual([])
    expect(
      await page.evaluate(() => document.documentElement.scrollWidth - innerWidth),
    ).toBeLessThanOrEqual(0)
    const { violations } = await new AxeBuilder({ page }).analyze()
    expect(
      violations.flatMap(({ id, nodes }) => nodes.map(({ html }) => `${id}: ${html}`)),
    ).toEqual([])
  })

test('the links of the header are inside the screen', async ({ page }) => {
  await page.goto('docs/')
  for (const link of await page.getByRole('banner').getByRole('link').all())
    if (await link.isVisible()) await expect(link).toBeInViewport({ ratio: 1 })
})

test('a deep link opens its heading', async ({ page }) => {
  await page.goto('docs/guide/install/#in-kubernetes')
  await expect(page.locator('#in-kubernetes')).toBeInViewport()
})

test('a search finds a page, keeps its address and opens the result', async ({ page }) => {
  await page.goto('docs/')
  const query = page.getByRole('searchbox', { name: 'Search the documentation' })
  await query.fill('quarantine agent')
  await query.press('Enter')
  await expect(page).toHaveURL(/docs\/search\/\?q=quarantine/)
  await page
    .getByRole('link', { name: /^Quarantine a faulty agent/ })
    .first()
    .click()
  await expect(page.getByRole('heading', { level: 1 })).toHaveText('Quarantine a faulty agent')
})

test('a search is there again after a visit to another page', async ({ page }) => {
  await page.goto('docs/search/?q=quarantine')
  await page
    .getByRole('link', { name: /^Quarantine a faulty agent/ })
    .first()
    .click()
  await expect(page.getByRole('heading', { level: 1 })).toHaveText('Quarantine a faulty agent')
  await page.goBack()
  await expect(page.locator('#query')).toHaveValue('quarantine')
  await expect(page.locator('#main').getByRole('status')).toContainText(/found|results/)
})

test('a search that did not load can be tried again', async ({ page }) => {
  await page.route('**/search.json', (route) => route.abort())
  await page.goto('docs/search/?q=quarantine')
  await expect(page.getByRole('button', { name: 'Try again' })).toBeVisible()
  await page.unroute('**/search.json')
  await page.getByRole('button', { name: 'Try again' }).click()
  await expect(page.locator('#main').getByRole('status')).toContainText(/found|results/)
})

test('a new Markdown file is private until explicitly published', () => {
  test.skip(test.info().project.name !== 'desktop', 'the same files on every screen')
  const root = mkdtempSync(fileURLToPath(new URL('.public-docs-fixture-', import.meta.url)))
  try {
    cpSync(new URL('../../../docs/', import.meta.url), join(root, 'docs'), { recursive: true })
    const privateFile = 'docs/guide/draft-example.md'
    writeFileSync(join(root, privateFile), '# Draft example\n')
    const docs = readDocs(root, '/kumonren/')
    expect(docs.some(({ file }) => file === 'docs/guide/install.md')).toBe(true)
    expect(docs.some(({ file }) => file === privateFile)).toBe(false)
  } finally {
    rmSync(root, { recursive: true, force: true })
  }
})

test('retired content is not published or indexed', async ({ request }) => {
  test.skip(test.info().project.name !== 'desktop', 'the same files on every screen')
  const retired = [
    'docs/adr',
    'docs/acceptance',
    'docs/comparison',
    'docs/references',
    'docs/roadmap',
    'docs/vision',
  ]
  for (const path of retired) {
    expect((await request.get(`${path}/`)).status(), path).toBe(404)
    expect((await request.get(`${path}.md`)).status(), path).toBe(404)
  }
  for (const path of ['api/decisions', 'api/roadmap', 'replay/', 'roadmap/'])
    expect((await request.get(path)).status(), path).toBe(404)

  const list = await (await request.get('llms.txt')).text()
  const search = await (await request.get('search.json')).json()
  for (const path of retired) {
    expect(list).not.toContain(`/${path}`)
    expect(search.some(({ id }: { id: string }) => id.startsWith(`/${path}/`))).toBe(false)
  }
})

test('a search without results says so', async ({ page }) => {
  await page.goto('docs/search/?q=zzzxqy')
  await expect(page.locator('#main').getByRole('status')).toHaveText(
    'Nothing found. Try fewer words.',
  )
})

test('the contents lead to another page, also on a phone', async ({ page }) => {
  await page.goto('docs/', { waitUntil: 'networkidle' })
  const contents = page.getByRole('button', { name: 'Contents' })
  if (await contents.isVisible()) await contents.click()
  const menu = page.getByRole('navigation', { name: 'Documentation' })
  await menu.getByRole('link', { name: 'Architecture' }).click()
  await expect(page.getByRole('heading', { level: 1 })).toHaveText('Architecture')
  if (await contents.isVisible()) await expect(menu).toBeHidden()
})

test('an unknown address says that the page does not exist', async ({ page }) => {
  await page.goto('docs/no-such-page/')
  await expect(page.getByRole('heading', { level: 1 })).toHaveText('This page does not exist')
})

test('every link and anchor inside the documentation has a target', async ({ request }) => {
  test.skip(test.info().project.name !== 'desktop', 'the same files on every screen')
  const found = new Map<string, Set<string>>()
  const links: [from: string, to: string][] = []
  const waiting = ['/kumonren/']
  while (waiting.length) {
    const path = waiting.pop()!
    if (found.has(path)) continue
    const response = await request.get(path)
    expect(response.status(), path).toBe(200)
    const html = (await response.text()).replace(/<script.*?<\/script>/gs, '')
    found.set(path, new Set([...html.matchAll(/ id="([^"]+)"/g)].map(([, id]) => id!)))
    if (!response.headers()['content-type']?.startsWith('text/html')) continue
    for (const [, href] of html.matchAll(/<a [^>]*?href="([^"]+)"/g)) {
      const url = new URL(href!, `http://site${path}`)
      if (url.host !== 'site') continue
      links.push([path, url.pathname + url.hash])
      waiting.push(url.pathname)
    }
  }
  for (const path of ['/docs/', '/docs/architecture/', '/docs/guide/install/', '/changelog/'])
    expect(found.has(`/kumonren${path}`), path).toBe(true)
  const broken = links.filter(([, to]) => {
    const [path, id] = to.split('#')
    return id && !found.get(path!)?.has(decodeURIComponent(id))
  })
  expect(broken).toEqual([])
})

test('language models and programs get the Markdown and the description of the API', async ({
  request,
}) => {
  const list = await (await request.get('llms.txt')).text()
  const install = 'https://i-hun.github.io/kumonren/docs/guide/install.md'
  expect(list).toContain(`(${install})`)
  const root = new URL('../../../docs/', import.meta.url)
  const markdown = await (await request.get('docs/guide/install.md')).text()
  expect(markdown).toContain('./deploy/compose/up.sh ')
  expect(markdown).toContain('](https://i-hun.github.io/kumonren/docs/guide/operator.md#models)')
  expect(markdown).toContain('](https://github.com/i-Hun/kumonren/blob/main/scripts/guide.py)')
  expect(await (await request.get('openapi.json')).json()).toEqual(
    JSON.parse(readFileSync(new URL('openapi.json', root), 'utf8')),
  )
})
