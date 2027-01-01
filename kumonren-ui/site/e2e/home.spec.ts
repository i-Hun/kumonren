import AxeBuilder from '@axe-core/playwright'
import { expect, test } from '@playwright/test'

test.beforeEach(async ({ page }) => {
  await page.emulateMedia({ reducedMotion: 'reduce' })
})

test('opens without errors, requests to other hosts or sideways scrolling', async ({ page }) => {
  const problems: string[] = []
  page.on('console', (message) => {
    if (['error', 'warning'].includes(message.type())) problems.push(message.text())
  })
  page.on('pageerror', (error) => problems.push(error.message))
  page.on('response', (response) => {
    if (!response.ok()) problems.push(`${response.status()} ${response.url()}`)
  })
  page.on('request', (request) => {
    if (!request.url().startsWith('http://127.0.0.1:')) problems.push(request.url())
  })
  await page.goto('./', { waitUntil: 'networkidle' })
  await expect(page.getByRole('heading', { level: 1 })).toHaveText(
    'Run AI agents for your whole company',
  )
  expect(problems).toEqual([])
  expect(
    await page.evaluate(() => document.documentElement.scrollWidth - innerWidth),
  ).toBeLessThanOrEqual(0)
})

test('every link inside the page has a target', async ({ page }) => {
  await page.goto('./')
  // Anchors on other pages are checked by the crawl in `docs.spec.ts`.
  const missing = await page.locator('a[href*="#"]').evaluateAll((links) =>
    (links as HTMLAnchorElement[])
      .filter((link) => link.host === location.host && link.pathname === location.pathname)
      .map((link) => link.hash.slice(1))
      .filter((id) => !document.getElementById(id)),
  )
  expect(missing).toEqual([])
})

test('has no accessibility violations', async ({ page }) => {
  await page.goto('./', { waitUntil: 'networkidle' })
  const all = await new AxeBuilder({ page }).disableRules('color-contrast').analyze()
  // The check of contrast ignores `clip-path`: it sees the black shape of the first
  // screen behind the text that stands on the white part.
  const contrast = await new AxeBuilder({ page })
    .withRules('color-contrast')
    .exclude('#top .copy')
    .analyze()
  expect(
    [...all.violations, ...contrast.violations].flatMap(({ id, nodes }) =>
      nodes.map(({ html }) => `${id}: ${html}`),
    ),
  ).toEqual([])
})

test('a person decides about the email', async ({ page }) => {
  await page.goto('./')
  const hero = page.locator('#top')
  await hero.getByRole('button', { name: 'Approve' }).click()
  await expect(hero.getByRole('status')).toHaveText('Approved once. The email was sent.')
})

test('a plan waits for the person who starts it', async ({ page }) => {
  await page.goto('./')
  const boards = page.locator('#boards')
  await expect(boards.getByRole('status')).toHaveText('4 steps. Waits for you.')
  await boards.getByRole('button', { name: 'Start plan' }).click()
  await boards.getByRole('button', { name: 'Accept the result' }).click()
  await expect(boards.getByRole('status')).toHaveText('Accepted.')
})

test('the limit of the company wins over the choice of a person', async ({ page }) => {
  await page.goto('./')
  const autonomy = page.locator('#autonomy')
  await expect(autonomy.getByText('Asks you first')).toHaveCount(1)
  await autonomy.getByLabel(/^Limited/).check()
  await expect(autonomy.getByText('Asks you first')).toHaveCount(2)
  await autonomy.getByLabel(/^Yolo/).check()
  await expect(autonomy.getByText('Asks you first')).toHaveCount(0)
  await autonomy.getByLabel('Reading only').check()
  await expect(autonomy.getByText('Asks you first')).toHaveCount(3)
})

test('a tool server that the company switches off is gone for everybody', async ({ page }) => {
  await page.goto('./')
  const row = page.getByRole('row', { name: /Issue tracker/ })
  await row.getByRole('switch').click()
  await expect(row.getByText('No', { exact: true })).toHaveCount(3)
})

test('the scenes play while they are in view and stop at their end', async ({ page }) => {
  await page.emulateMedia({ reducedMotion: 'no-preference' })
  await page.goto('./')
  const boards = page.locator('#boards')
  await expect(boards.getByRole('button', { name: 'Accept' })).toHaveCount(0)
  // The fonts move the page while they load.
  await page.waitForLoadState('networkidle')
  await boards.locator('.kb').evaluate((board) => board.scrollIntoView({ block: 'center' }))
  await expect(boards.getByRole('button', { name: 'Accept' })).toHaveCount(2, { timeout: 12_000 })
  await boards.getByRole('button', { name: 'Replay' }).click()
  await expect(boards.getByRole('button', { name: 'Accept' })).toHaveCount(0)
})
