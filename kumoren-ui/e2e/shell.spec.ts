import { expect, test } from './clean'

test.use({ signedOut: true })

test('the home page renders with the styles of Nuxt UI and an icon', async ({ page }) => {
  await page.goto('/app/')

  await expect(
    page.getByRole('heading', { name: 'The new interface is being built' }),
  ).toBeVisible()
  const link = page.getByRole('link', { name: 'Open the current pages' })
  await expect(link).toHaveAttribute('href', '/')
  // The primary color reaches the button: green-500 of Tailwind, not the
  // transparent background of an unstyled link.
  await expect(link).toHaveCSS('background-color', /oklch\(0\.723 0\.219 149\.\d+\)/)
  const icon = page.locator('header svg')
  await expect(icon).toBeVisible()
  await expect(icon.locator('path')).not.toHaveCount(0)
  await page.waitForLoadState('networkidle')
})

test('a deep link opens the application', async ({ page }) => {
  await page.goto('/app/some/deep/link')

  await expect(page.getByRole('heading', { name: 'There is no such page' })).toBeVisible()
  await page.getByRole('link', { name: 'Home of the new interface' }).click()
  await expect(page).toHaveURL(/\/app\/?$/)
  await page.waitForLoadState('networkidle')
})
