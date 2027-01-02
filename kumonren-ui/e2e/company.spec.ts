import type { Locator, Page, PlaywrightWorkerArgs } from '@playwright/test'
import { expect } from './fixtures'
import { operator } from './companyStand'
import { companyOptions, signInAs, test } from './companyFixtures'

const signIn = 'Sign in with your company account'
test.use(companyOptions)

/** A new team with these people, made by the administrator. */
async function teamOf(
  playwright: PlaywrightWorkerArgs['playwright'],
  baseURL: string | undefined,
  team: string,
  people: [id: string, role: 'member' | 'lead'][],
) {
  const administrator = await playwright.request.newContext({
    baseURL,
    ignoreHTTPSErrors: true,
    extraHTTPHeaders: { authorization: `Bearer ${operator.token}` },
  })
  await expect(await administrator.post('/api/v1/teams', { data: { team } })).toBeOK()
  for (const [id, role] of people) {
    const path = `/api/v1/teams/${team}/members/${id}`
    await expect(await administrator.put(path, { data: { role, seen: 0 } })).toBeOK()
  }
  await administrator.dispose()
}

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

test.describe('the tool servers', () => {
  // The hub refuses somebody who is no administrator, and the browser says so.
  test.use({ refusals: ['401 /api/v1/me', '403 /api/v1/mcp-servers'] })

  test('somebody who is no administrator sees nothing of the tool servers', async ({ page }) => {
    await begin(page, '/app/mcp-servers')
    await page.getByRole('link', { name: 'Continue as Sam' }).click()
    await expect(page).toHaveURL('/app/mcp-servers')
    await expect(page.getByRole('main')).toContainText(
      'Only an administrator or an operator manages tool servers.',
    )
    await expect(page.getByRole('link', { name: 'Tool servers' })).toHaveCount(0)
    await expect(page.getByRole('main')).not.toContainText('calendar')
    // Asked from the page: only the browser trusts the certificate of the stand.
    expect(await page.evaluate(async () => (await fetch('/api/v1/mcp-servers')).status)).toBe(403)
  })
})

test('memory: a member changes what they shared, a lead all of the team, an outsider nothing', async ({
  page: member,
  browser,
  playwright,
  baseURL,
}) => {
  test.slow()
  const team = `memory-${Date.now().toString(36)}`
  const lead = await (await browser.newContext()).newPage()
  const outsider = await (await browser.newContext()).newPage()
  const maxId = await signInAs(member, 'Max')
  const leaId = await signInAs(lead, 'Lea')
  await signInAs(outsider, 'Otto')

  await teamOf(playwright, baseURL, team, [
    [maxId, 'member'],
    [leaId, 'lead'],
  ])

  const row = (person: Page, text: string) =>
    person.getByRole('list', { name: 'Records' }).getByRole('listitem').filter({ hasText: text })
  const addAndShare = async (person: Page, text: string) => {
    await person.goto('/app/memory')
    await person.getByRole('textbox', { name: 'New record' }).fill(text)
    await person.getByRole('button', { name: 'Add', exact: true }).click()
    await person.getByRole('combobox', { name: `Team to share with: ${text}` }).click()
    await person.getByRole('option', { name: team, exact: true }).click()
    await person.getByRole('button', { name: `Share: ${text}` }).click()
    await expect(person.getByText(`Team ${team} has a copy.`)).toBeVisible()
  }
  const openTeam = async (person: Page) => {
    await person.goto(`/app/memory?team=${team}`)
    await expect(person.getByRole('combobox', { name: 'Whose records' })).toHaveText(`Team ${team}`)
  }
  const printer = 'Max: the printer is upstairs.'
  const plant = 'Lea: water the plant on Friday.'
  await addAndShare(member, printer)
  await addAndShare(lead, plant)
  // The own records of a person are theirs alone.
  await expect(row(lead, printer)).toHaveCount(0)

  await openTeam(member)
  await expect(row(member, printer)).toContainText('Shared by you')
  await expect(row(member, plant)).toContainText('Shared by Lea')
  await expect(row(member, plant).getByRole('button')).toHaveCount(0)
  await member.getByRole('button', { name: `Correct: ${printer}` }).click()
  const corrected = 'Max: the printer is downstairs.'
  await member.getByRole('textbox', { name: 'Text of the record' }).fill(corrected)
  await member.getByRole('button', { name: 'Save' }).click()
  await expect(row(member, corrected)).toContainText('Corrected on')

  await openTeam(lead)
  await expect(row(lead, corrected)).toContainText('Shared by Max')
  await expect(lead.getByRole('button', { name: `Correct: ${corrected}` })).toBeVisible()
  await lead.getByRole('button', { name: `Delete: ${corrected}` }).click()
  await lead.getByRole('button', { name: 'Delete for good' }).click()
  await expect(row(lead, corrected)).toHaveCount(0)
  await expect(row(lead, plant)).toHaveCount(1)

  await outsider.goto('/app/memory')
  await expect(outsider.getByText('Nothing is kept yet.')).toBeVisible()
  await outsider.getByRole('combobox', { name: 'Whose records' }).click()
  await expect(outsider.getByRole('option')).toHaveText(['Yours'])
  await outsider.goto(`/app/memory?team=${team}`)
  await expect(outsider.getByRole('alert')).toHaveText(
    'There is no such team, or it is not for you.',
  )
  await expect(outsider.getByText(plant)).toHaveCount(0)

  await lead.context().close()
  await outsider.context().close()
})

test('a member gives a card to a colleague from a phone, and the colleague starts it', async ({
  page: member,
  browser,
  playwright,
  baseURL,
}) => {
  test.slow()
  const team = `colleague-${Date.now().toString(36)}`
  const colleague = await (await browser.newContext()).newPage()
  const maxId = await signInAs(member, 'Max')
  const leaId = await signInAs(colleague, 'Lea')
  await teamOf(playwright, baseURL, team, [
    [maxId, 'member'],
    [leaId, 'member'],
  ])

  await member.setViewportSize({ width: 360, height: 740 })
  await member.goto(`/app/teams/${team}/board?view=table`)
  await member.getByRole('textbox', { name: 'Title' }).fill('Call the printer')
  await member.getByRole('radio', { name: 'A colleague' }).click()
  await expect(member.getByRole('button', { name: 'Add task' })).toBeDisabled()
  await member.getByRole('button', { name: 'A colleague' }).click()
  await member.getByRole('option', { name: 'Lea', exact: true }).click()
  expect(await member.evaluate(() => document.scrollingElement!.scrollWidth)).toBe(360)
  await member.getByRole('button', { name: 'Add task' }).click()
  await member.getByRole('link', { name: 'Call the printer' }).click()
  await expect(member.getByText(/Assignee:/).getByText('Lea', { exact: true })).toBeVisible()
  await expect(member.getByRole('main')).not.toContainText(leaId.slice(0, 8))
  expect(await member.evaluate(() => document.scrollingElement!.scrollWidth)).toBe(360)

  await colleague.goto(`/app/teams/${team}/board?view=table`)
  await colleague.getByRole('link', { name: 'Call the printer' }).click()
  await colleague.getByRole('button', { name: 'Start' }).click()
  await expect(colleague.getByRole('textbox', { name: 'Result' })).toBeVisible()
  await expect(colleague.getByRole('main')).toContainText('create by Max')
  await expect(colleague.getByRole('main')).not.toContainText(maxId.slice(0, 8))
  await colleague.close()
})
