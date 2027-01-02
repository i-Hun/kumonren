// Use bare Playwright fixtures here: the navigation intentionally starts off-origin.
import { expect, test } from '@playwright/test'

test('the numeric browser alias redirects a deep link to the canonical origin', async ({
  page,
  baseURL,
}) => {
  const canonical = new URL('/app/skills?from=bookmark', baseURL)
  const alias = new URL(canonical)
  alias.hostname = '127.0.0.1'

  const response = await page.goto(alias.href)
  expect(response?.request().redirectedFrom()?.url()).toBe(alias.href)
  expect(response?.url()).toBe(canonical.href)
  expect(response?.status()).toBe(200)
  await expect(page).toHaveURL(canonical.href)
})

test('the numeric API origin serves keys without a redirect', async ({ request, baseURL }) => {
  const keys = new URL('/api/v1/keys', baseURL)
  keys.hostname = '127.0.0.1'

  const response = await request.get(keys.href, {
    headers: { Authorization: `Bearer ${process.env.E2E_TOKEN}` },
    maxRedirects: 0,
  })
  expect(response.status()).toBe(200)
  expect(await response.json()).toMatchObject({
    keys: expect.any(Array),
    managed: expect.any(Array),
    reviewed: expect.any(Array),
    makes_team_keys: expect.any(Boolean),
    works_while_away: expect.any(Boolean),
  })
})
