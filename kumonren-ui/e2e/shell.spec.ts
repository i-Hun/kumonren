import { expect, signIn, test } from './fixtures'

test('the first page has the styles of Nuxt UI, its icons and our font', async ({ page }) => {
  await page.goto('/app/')
  await signIn(page)

  await expect(page.getByRole('heading', { name: 'What should the agent do?' })).toBeVisible()
  // The color of the design reaches the button.
  const send = page.getByRole('button', { name: 'Send', exact: true })
  await expect(send).toHaveCSS('background-color', 'rgb(26, 95, 224)')
  await expect(send.locator('svg path')).not.toHaveCount(0)
  // Both files of the font come from the hub.
  const loaded = await page.evaluate(async () => {
    const faces = await document.fonts.load("16px 'IBM Plex Sans'", 'Hello, Привет')
    return faces.map(({ family, status }) => `${family} ${status}`)
  })
  expect(loaded).toEqual(['IBM Plex Sans loaded', 'IBM Plex Sans loaded'])
})

test('an address that is not there says so', async ({ page }) => {
  await page.goto('/app/some/deep/link')
  await signIn(page)

  await expect(page.getByRole('heading', { name: 'There is no such page' })).toBeVisible()
  await page.getByRole('main').getByRole('link', { name: 'New conversation' }).click()
  await expect(page).toHaveURL(/\/app\/?$/)
  await page.waitForLoadState('networkidle')
})

test('a small screen has the menu behind a button', async ({ page }) => {
  await page.setViewportSize({ width: 390, height: 780 })
  await page.goto('/app/')
  await page.getByLabel('Local access token').fill(process.env.E2E_TOKEN!)
  await page.getByRole('button', { name: 'Sign in' }).click()
  await expect(page.getByRole('button', { name: 'Sign out' })).toBeHidden()

  await page.getByRole('button', { name: 'Menu' }).click()
  await expect(page.getByRole('link', { name: 'Teams' })).toHaveAttribute('href', '/app/teams')
  await page.getByRole('button', { name: 'Sign out' }).click()
  await expect(page.getByRole('heading', { name: 'Sign in' })).toBeVisible()
})
