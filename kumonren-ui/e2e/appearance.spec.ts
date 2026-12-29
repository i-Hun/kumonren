import type { Page } from '@playwright/test'
import { expect, signIn, test } from './fixtures'

const start = (page: Page) => page.getByRole('link', { name: 'New conversation' })
const ground = (page: Page) =>
  start(page).evaluate((button) => getComputedStyle(button).backgroundColor)

test('a chosen color and theme stay after a reload, without a flash', async ({ page }) => {
  await page.goto('/app/appearance')
  await signIn(page)
  const before = await ground(page)
  await page.getByText('Yellow', { exact: true }).click()
  await page.getByText('Dark', { exact: true }).click()
  await expect(page.locator('html')).toContainClass('dark')
  await expect(start(page)).not.toHaveCSS('background-color', before)
  await page.waitForTimeout(300)
  const chosen = await ground(page)

  // Every frame notes the color of the first filled button, from the first one on.
  await page.addInitScript(() => {
    const seen = new Set<string>()
    Object.assign(window, { seen })
    const look = () => {
      // The filled buttons are the ones with an inner edge of the main color.
      const button = document.querySelector('[class*="--lead-edge"]')
      if (button) seen.add(getComputedStyle(button).backgroundColor)
      requestAnimationFrame(look)
    }
    requestAnimationFrame(look)
  })
  await page.reload()
  await expect(start(page)).toBeVisible()
  await page.waitForTimeout(500)
  const seen = await page.evaluate(() => [...(window as unknown as { seen: Set<string> }).seen])
  expect(seen).toEqual([chosen])
  await expect(page.getByRole('radio', { name: 'Yellow' })).toBeChecked()
  await expect(page.getByRole('radio', { name: 'Dark' })).toBeChecked()
})

test('a color of one’s own is taken from the hex field', async ({ page }) => {
  await page.goto('/app/appearance')
  await signIn(page)
  const field = page.getByRole('textbox', { name: 'Your own color' })
  await field.fill('#123456')
  await expect(start(page)).toHaveCSS('background-color', 'rgb(18, 52, 86)')
  await field.fill('#12')
  await expect(page.getByRole('alert')).toHaveText('Six digits, like #1a5fe0')
  await expect(start(page)).toHaveCSS('background-color', 'rgb(18, 52, 86)')
})
