import type { Locator, Page } from '@playwright/test'
import { expect, test as base } from './fixtures'
import { stand } from './companyStand'

const test = base.extend({
  launchOptions: async ({ launchOptions }, use) => {
    await stand((pin) =>
      use({ ...launchOptions, args: [`--ignore-certificate-errors-spki-list=${pin}`] }),
    )
  },
})

const signIn = 'Sign in with your company account'
test.use({ baseURL: 'https://127.0.0.1:4461', company: 'https://localhost:4461/authorize' })

async function begin(page: Page, path: string) {
  await page.goto(path)
  await page.getByRole('link', { name: signIn }).click()
}

test('company sign-in returns to the page that asked, and sign-out survives a reload', async ({
  page,
}) => {
  await begin(page, '/app/background')
  const company = page.getByRole('link', { name: signIn })
  await page.getByRole('link', { name: 'Continue as Sam' }).click()
  await expect(page).toHaveURL('/app/background')
  await expect(page.getByRole('heading', { name: 'Work while you are away' })).toBeVisible()
  await page.getByRole('button', { name: 'Sign out' }).click()
  await expect(company).toBeVisible()
  await page.reload()
  await expect(company).toBeVisible()
})

test('the company refuses, and the person can try again', async ({ page }) => {
  await begin(page, '/app/')
  await page.getByRole('link', { name: 'Refuse' }).click()
  await expect(page.getByRole('alert')).toHaveText('Your company did not let you in.')
  await expect(page.getByRole('link', { name: signIn })).toBeVisible()
})

test('the choice to skip background access at sign-in lasts until allowed again', async ({
  page,
}) => {
  const absent = page.getByText('Kumonren has no permission to work for you while you are away.')
  const withdrawn = page.getByText(/You have withdrawn the permission/)
  const signInAsSam = async () => {
    await begin(page, '/app/background')
    await page.getByRole('link', { name: 'Continue as Sam' }).click()
    await expect(page).toHaveURL('/app/background')
  }

  const expectSaved = async (state: Locator) => {
    await expect(state).toBeVisible()
    await page.reload()
    await expect(state).toBeVisible()
    await page.getByRole('button', { name: 'Sign out' }).click()
    await expect(page.getByRole('link', { name: signIn })).toBeVisible()
    await signInAsSam()
    await expect(state).toBeVisible()
  }

  await signInAsSam()
  await expect(absent).toBeVisible()
  await page.getByRole('button', { name: 'Do not ask at sign-in' }).click()
  await expectSaved(withdrawn)

  await page.getByRole('button', { name: 'Allow again' }).click()
  await expectSaved(absent)
  await expect(page.getByRole('link', { name: 'Allow', exact: true })).toBeVisible()
})

test('a company user allows work while away and withdraws that permission', async ({ page }) => {
  await begin(page, '/app/background')
  await page.getByRole('link', { name: 'Continue as Sam' }).click()
  await page.getByRole('link', { name: 'Allow', exact: true }).click()
  await page.getByRole('link', { name: 'Allow offline access' }).click()
  await expect(page).toHaveURL('/app/background')
  await expect(page.getByText('Kumonren may finish your work while you are away.')).toBeVisible()
  await page.getByRole('button', { name: 'Withdraw' }).click()
  await expect(page.getByText(/You have withdrawn the permission/)).toBeVisible()
  await page.reload()
  await expect(page.getByRole('button', { name: 'Allow again' })).toBeVisible()
})

test('sign-in connects the calendar without another click', async ({ page }) => {
  await begin(page, '/app/connections')
  await page.getByRole('link', { name: 'Continue as Sam' }).click()
  await expect(page.getByRole('button', { name: 'Disconnect calendar' })).toBeVisible()
})

test('a slow provider can be left out without losing the session', async ({ page, company }) => {
  await begin(page, '/app/connections')
  const slow = (url: URL) =>
    url.origin + url.pathname === company && url.searchParams.get('client_id') === 'calendar'
  // Stop only the navigation to the calendar, as with the browser's Stop
  // button. Playwright waits for navigation to end before it clicks a link.
  await page.route(slow, (route) => route.abort('aborted'))
  const leaving = page.waitForRequest((request) => slow(new URL(request.url())))
  await page.getByRole('link', { name: 'Continue as Sam' }).click()
  await leaving
  await expect(page.getByRole('link', { name: 'calendar' })).toBeVisible()
  await page.getByRole('link', { name: 'Go on without it' }).click()
  await expect(page.getByRole('button', { name: 'Connect calendar', exact: true })).toBeVisible()
})

test('somebody who is no administrator sees nothing of the tool servers', async ({ page }) => {
  await begin(page, '/app/mcp-servers')
  await page.getByRole('link', { name: 'Continue as Sam' }).click()
  await expect(page).toHaveURL('/app/mcp-servers')
  await expect(page.getByRole('main')).toContainText('Only an administrator manages tool servers.')
  await expect(page.getByRole('link', { name: 'Tool servers' })).toHaveCount(0)
  await expect(page.getByRole('main')).not.toContainText('calendar')
  expect((await page.request.get('/api/v1/mcp-servers')).status()).toBe(403)
})
