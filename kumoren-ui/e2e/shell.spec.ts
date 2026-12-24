import { expect, test as base } from '@playwright/test'

// Every test fails on a violation of the content security policy, on a console
// error and on a request that leaves the origin of the hub.
const test = base.extend<{ clean: null }>({
  clean: [
    async ({ page, baseURL }, use) => {
      const problems: string[] = []
      const origin = new URL(baseURL!).origin
      await page.exposeFunction('reportViolation', (text: string) => problems.push(text))
      await page.addInitScript(() => {
        document.addEventListener('securitypolicyviolation', (event) => {
          const report = (window as unknown as { reportViolation: (text: string) => void })
            .reportViolation
          report(`policy: ${event.violatedDirective} ${event.blockedURI} ${event.sample}`)
        })
      })
      page.on('console', (message) => {
        if (message.type() === 'error') problems.push(`console: ${message.text()}`)
      })
      page.on('pageerror', (error) => problems.push(`error: ${error.message}`))
      page.on('request', (request) => {
        const url = new URL(request.url())
        if (url.protocol !== 'data:' && url.origin !== origin) problems.push(`foreign: ${url}`)
      })
      await use(null)
      expect(problems).toEqual([])
    },
    { auto: true },
  ],
})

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
