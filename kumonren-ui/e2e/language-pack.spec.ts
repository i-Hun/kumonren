import { readFileSync } from 'node:fs'
import { expect, test } from './fixtures'

const french = JSON.parse(
  readFileSync(new URL('../../docs/guide/examples/language-pack.fr.json', import.meta.url), 'utf8'),
)

test.use({ refusals: ['401 /api/v1/me', '422 /api/v1/browser-session'] })

test('uses a reviewed language under the hub CSP and forgets it when the pack is removed', async ({
  page,
}) => {
  let pack = 200
  let writes = 0
  await page.route('**/app/language-pack.json', (route) =>
    route.fulfill(pack === 200 ? { json: french } : { status: pack }),
  )
  await page.route('**/api/v1/me', (route) => route.fulfill({ status: 401 }))
  await page.route('**/api/v1/sign-in', (route) => route.fulfill({ json: { kind: 'token' } }))
  await page.route('**/api/v1/browser-session', (route) =>
    route.fulfill({ status: 422, json: { error: 'example_refusal' } }),
  )
  await page.route('**/api/v1/me/language', (route) => {
    writes++
    return route.fulfill({ status: 204 })
  })

  const response = await page.goto('/app/')
  const csp = response?.headers()['content-security-policy'] ?? ''
  expect(csp).toContain("script-src 'self'")
  expect(csp).not.toContain('unsafe-eval')
  const html = page.locator('html')
  const heading = page.getByRole('heading', { level: 1 })
  const select = page.locator('select')
  const option = select.locator('option[value=fr]')
  await expect(heading).toHaveText('Sign in to Kumonren')
  await expect(html).toHaveAttribute('lang', 'en')
  await expect(option).toHaveText('Français')
  await expect(option).toHaveAttribute('lang', 'fr')
  await select.selectOption('fr')
  await expect(heading).toHaveText('Connexion à Kumonren')
  await expect(html).toHaveAttribute('lang', 'fr')
  await page.getByLabel('Local access token').fill('test-token')
  await page.getByRole('button', { name: 'Sign in', exact: true }).click()
  await expect(page.getByRole('alert')).toHaveText(
    'Le serveur a refusé la demande : example_refusal (422).',
  )
  await page.reload()
  await expect(heading).toHaveText('Connexion à Kumonren')
  await expect(select).toHaveValue('fr')

  pack = 404
  await page.reload()
  await expect(heading).toHaveText('Sign in to Kumonren')
  await expect(html).toHaveAttribute('lang', 'en')
  await expect(option).toHaveCount(0)
  await select.selectOption('ru')
  await expect(heading).toHaveText('Вход в Kumonren')
  await expect(html).toHaveAttribute('lang', 'ru')
  pack = 200
  await page.reload()
  await expect(option).toHaveText('Français')
  await expect(heading).toHaveText('Sign in to Kumonren')
  expect(writes).toBe(0)
})
