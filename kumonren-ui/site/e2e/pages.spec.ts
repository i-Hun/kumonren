import { expect, test } from '@playwright/test'

test('the gallery has the agents of the hub and the commands of the guide', async ({ page }) => {
  await page.goto('gallery/')
  for (const name of ['coder', 'on-call', 'planner'])
    await expect(page.getByRole('heading', { name, exact: true })).toBeVisible()
  await expect(page.locator('#agents pre').first()).toContainText('name: coder')
  await expect(page.locator('#recipes pre').first()).toContainText('./deploy/compose/up.sh')
})

test('the changelog has a useful empty state without named pull requests', async ({ page }) => {
  await page.goto('changelog/')
  await expect(page.getByRole('heading', { name: 'Changelog' })).toBeVisible()
  const entries = page.getByRole('link', { name: /^Pull request \d+:/ })
  if (await entries.first().isVisible())
    await expect(page.getByText('No pull requests are recorded in this history.')).toHaveCount(0)
  else await expect(page.getByText('No pull requests are recorded in this history.')).toBeVisible()
})

test('the pictures of the web interface are there', async ({ page }) => {
  await page.goto('screens/', { waitUntil: 'networkidle' })
  const widths = await page.locator('.screen img').evaluateAll((images) =>
    images.map((image) => {
      const { naturalWidth, width, height } = image as HTMLImageElement
      // The page reserves the right space for each.
      return [naturalWidth, Math.round((width / height) * 10) / 10]
    }),
  )
  expect(widths).toEqual([
    [2880, 1.6],
    [3760, 2.1],
    [2880, 1.6],
  ])
})

test('links to a page have the cover as their preview picture', async ({ page, request }) => {
  for (const address of ['./', 'docs/guide/install/']) {
    await page.goto(address)
    await expect(page.locator('meta[property="og:image"]')).toHaveAttribute(
      'content',
      'https://i-hun.github.io/kumonren/brand/cover.png',
    )
  }
  const picture = await request.get('brand/cover.png')
  expect(picture.status()).toBe(200)
  expect(picture.headers()['content-type']).toBe('image/png')
})
