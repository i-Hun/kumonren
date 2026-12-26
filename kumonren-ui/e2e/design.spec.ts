import { AxeBuilder } from '@axe-core/playwright'
import type { Page } from '@playwright/test'
import { begin, expect, joinNewTeam, signIn, test } from './fixtures'

async function readable(page: Page, where: string) {
  for (const colorScheme of ['light', 'dark'] as const) {
    await page.emulateMedia({ colorScheme, reducedMotion: 'reduce' })
    await expect(page.locator('html')).toContainClass(colorScheme)
    await page.evaluate(async () => {
      const finite = document
        .getAnimations()
        .filter((animation) => animation.effect?.getComputedTiming().endTime !== Infinity)
      await Promise.allSettled(finite.map((animation) => animation.finished))
    })

    const { violations } = await new AxeBuilder({ page })
      .withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa'])
      .analyze()
    const details = violations.flatMap(({ id, nodes }) => nodes.map(({ html }) => `${id}: ${html}`))
    expect(violations, `${where} (${colorScheme})\n${details.join('\n')}`).toEqual([])
  }
}

async function readablePage(page: Page, name: string) {
  await expect(page.getByRole('heading', { level: 1, name, exact: true })).toBeVisible()
  await page.waitForLoadState('networkidle')
  await readable(page, name)
}

test('sign-in and the main pages are accessible in both themes', async ({ page }) => {
  test.slow()
  await page.goto('/app/')
  await readablePage(page, 'Sign in to Kumonren')
  await signIn(page)
  await readablePage(page, 'What should the agent do?')

  for (const [path, title] of [
    ['agents', 'Agents'],
    ['skills', 'Skills'],
    ['proposals', 'Proposed changes'],
    ['people', 'People'],
    ['audit', 'Action log'],
    ['teams', 'Teams'],
    ['schedules', 'Schedules and events'],
    ['keys', 'Keys for programs'],
    ['connections', 'Your accounts'],
    ['instructions', 'Your instructions'],
    ['mattermost', 'Mattermost'],
    ['appearance', 'Appearance'],
    ['nowhere', 'Not found'],
  ] as const) {
    await page.goto(`/app/${path}`)
    await readablePage(page, title)
  }
})

test('the approval request is accessible in both themes and can be denied', async ({ page }) => {
  await begin(page, 'Send a letter')
  const heading = page.getByRole('heading', { name: 'Allow send?', exact: true })
  await expect(heading).toBeVisible()
  await readable(page, 'Allow send?')
  await page.getByRole('button', { name: 'Deny' }).click()
  await expect(heading).toBeHidden()
})

for (const color of ['#1a5fe0', '#ffff00']) {
  test(`a conversation and a board are accessible with ${color}`, async ({ page }) => {
    test.slow()
    await page.addInitScript((main) => localStorage.setItem('main-color', main), color)
    await begin(page, 'Send a letter')
    await expect(page.getByRole('heading', { name: 'Allow send?', exact: true })).toBeVisible()
    await readable(page, `conversation, ${color}`)
    await page.getByRole('button', { name: 'Deny' }).click()

    const team = `colors-${Date.now().toString(36)}`
    await joinNewTeam(page, team)
    await page.goto(`/app/teams/${team}/board`)
    await page.getByRole('textbox', { name: 'Title' }).fill('Order paper')
    await page.getByRole('button', { name: 'Add task' }).click()
    await expect(page.getByRole('link', { name: 'Order paper' })).toBeVisible()
    await page.getByRole('textbox', { name: 'Title' }).fill('Print the catalogue')
    await page.getByRole('checkbox', { name: 'Order paper' }).click()
    await page.getByRole('button', { name: 'Add task' }).click()
    await expect(page.getByText('Waits for: Order paper')).toBeVisible()
    await expect(page.getByRole('heading', { name: 'ready', exact: true })).toBeVisible()
    await expect(page.getByRole('heading', { name: 'todo', exact: true })).toBeVisible()
    await page.waitForLoadState('networkidle')
    await readable(page, `board, ${color}`)

    await page.getByRole('link', { name: 'Print the catalogue' }).click()
    await readablePage(page, 'Print the catalogue')
  })
}

test('the hub serves all three page icons as images', async ({ page }) => {
  await page.goto('/app/')
  const icons = page.locator('link[rel="icon"]')
  await expect(icons).toHaveCount(3)
  for (const icon of await icons.all()) {
    const href = await icon.evaluate((link: HTMLLinkElement) => link.href)
    const response = await page.request.get(href)
    expect(response.status(), href).toBe(200)
    expect(response.headers()['content-type'], href).toMatch(/^image\//i)
  }
})
