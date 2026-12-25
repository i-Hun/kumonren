import { randomBytes } from 'node:crypto'
import type { Page } from '@playwright/test'
import { begin, expect, signIn, test, write } from './fixtures'

/** The hub keeps the conversations of other tests: these words are only of this one. */
const own = (words: string) => `${words} ${randomBytes(4).toString('hex')}`
const list = (page: Page) => page.getByRole('navigation', { name: 'Conversations' })

async function choose(page: Page, title: string, action: string) {
  await page.getByRole('button', { name: `Actions for ${title}` }).click()
  await page.getByRole('menuitem', { name: action }).click()
}

test('the list names conversations, renames them and lets them go', async ({ page }) => {
  const [first, second, renamed] = [own('First'), own('Second'), own('Renamed <b>')]
  await begin(page, first)
  await expect(page.getByText(`You wrote: ${first}`)).toBeVisible()
  const address = page.url()
  await page.getByRole('link', { name: 'New conversation' }).click()
  // Both pages have a box of the message: write only into the box of the new one.
  await expect(page.getByRole('heading', { name: 'What should the agent do?' })).toBeVisible()
  await write(page, second)
  await expect(page.getByText(`You wrote: ${second}`)).toBeVisible()

  // The newest is first, and the open one is marked.
  const links = list(page).getByRole('link')
  await expect(links.nth(0)).toHaveText(second)
  await expect(links.nth(1)).toHaveText(first)
  await expect(links.nth(0)).toHaveAttribute('aria-current', 'page')
  await expect(list(page).getByRole('heading').first()).toHaveText('Today')

  await choose(page, second, 'Rename')
  const field = page.getByRole('dialog').getByRole('textbox', { name: 'Title' })
  await expect(field).toHaveValue(second)
  await expect(field).toBeFocused()
  // The old title is selected: the first key replaces it.
  await page.keyboard.type(renamed)
  await page.keyboard.press('Enter')
  await expect(page.getByRole('dialog')).toBeHidden()
  await expect(page.getByRole('button', { name: `Actions for ${renamed}` })).toBeFocused()
  await expect(page.getByRole('heading', { level: 1 })).toHaveText(renamed)
  await expect(page).toHaveTitle(`${renamed} · Kumonren`)
  await page.reload()
  await expect(links.nth(0)).toHaveText(renamed)

  await list(page).getByRole('link', { name: first }).click()
  await expect(page).toHaveURL(address)
  await expect(page.getByText(`You wrote: ${first}`)).toBeVisible()
  await choose(page, first, 'Remove from list')
  await page.getByRole('dialog').getByRole('button', { name: 'Remove' }).click()
  await expect(page.getByRole('dialog')).toBeHidden()
  await expect(list(page).getByRole('link', { name: first })).toHaveCount(0)
  // The page stays, and also opens again by its address.
  await expect(page).toHaveURL(address)
  await page.reload()
  await expect(page.getByText(`You wrote: ${first}`)).toBeVisible()
  await expect(links.nth(0)).toHaveText(renamed)
  await expect(list(page).getByRole('link', { name: first })).toHaveCount(0)

  await write(page, 'Are you still there?')
  await expect(links.nth(0)).toHaveText(first)
})

test.describe('a title that the hub refuses', () => {
  test('stays in the dialog with the reason', async ({ page, refusals }) => {
    const title = own('Hello')
    await begin(page, title)
    const { pathname } = new URL(page.url())
    refusals.push(`422 ${pathname.replace('/app/c/', '/api/v1/sessions/')}/title`)
    await choose(page, title, 'Rename')
    const dialog = page.getByRole('dialog')
    await dialog.getByRole('textbox', { name: 'Title' }).fill(' ')
    await dialog.getByRole('button', { name: 'Save' }).click()

    await expect(dialog.getByText('Use one line of 1 to 200 characters.')).toBeVisible()
    await page.keyboard.press('Escape')
    await expect(dialog).toBeHidden()
    await expect(list(page).getByRole('link').first()).toHaveText(title)
  })
})

test.describe('a removal that the hub cannot do', () => {
  test('keeps the conversation and gives the focus back', async ({ page, refusals }) => {
    const title = own('Stays')
    await begin(page, title)
    await expect(page.getByText(`You wrote: ${title}`)).toBeVisible()
    const path = new URL(page.url()).pathname.replace('/app/c/', '/api/v1/sessions/')
    refusals.push(`503 ${path}`)
    await page.route(`**${path}`, (route) =>
      route.request().method() === 'DELETE'
        ? route.fulfill({ status: 503, json: { error: 'try_again' } })
        : route.fallback(),
    )
    await choose(page, title, 'Remove from list')
    const dialog = page.getByRole('dialog')
    const remove = dialog.getByRole('button', { name: 'Remove' })
    await remove.click()

    await expect(dialog.getByRole('alert')).toContainText('The hub cannot do this right now.')
    await expect(remove).toBeFocused()
    await page.keyboard.press('Escape')
    await expect(dialog).toBeHidden()
    await expect(page.getByRole('button', { name: `Actions for ${title}` })).toBeFocused()
    await expect(list(page).getByRole('link', { name: title })).toBeVisible()
  })
})

test('on a small screen the list is in the menu, which closes after a choice', async ({ page }) => {
  await page.setViewportSize({ width: 390, height: 780 })
  const title = own('From the phone')
  await page.goto('/app/')
  await page.getByLabel('Local access token').fill(process.env.E2E_TOKEN!)
  await page.getByRole('button', { name: 'Sign in' }).click()
  await write(page, title)
  await expect(page.getByText(`You wrote: ${title}`)).toBeVisible()
  await expect(list(page)).toBeHidden()

  await page.getByRole('button', { name: 'Menu' }).click()
  await page.getByRole('link', { name: 'New conversation' }).click()
  await expect(page.getByRole('heading', { name: 'What should the agent do?' })).toBeVisible()
  await expect(list(page)).toBeHidden()
  await page.getByRole('button', { name: 'Menu' }).click()
  await expect(page.getByRole('button', { name: `Actions for ${title}` })).toBeVisible()
  await list(page).getByRole('link', { name: title }).click()
  await expect(page.getByRole('heading', { level: 1 })).toHaveText(title)
  await expect(list(page)).toBeHidden()
  // The open conversation is a choice too.
  await page.getByRole('button', { name: 'Menu' }).click()
  await list(page).getByRole('link', { name: title }).click()
  await expect(list(page)).toBeHidden()
})

test('a long list scrolls and leaves the end of the menu in sight', async ({ page }) => {
  const sessions = Array.from({ length: 50 }, (_, index) => ({
    name: `s-${index}`,
    team: null,
    title: `Conversation ${index}`,
    last_message_at: '2026-01-01T08:00:00Z',
  }))
  await page.route('**/api/v1/sessions', (route) =>
    route.fulfill({ json: { sessions, next_cursor: null } }),
  )
  await page.goto('/app/')
  await signIn(page)

  await expect(list(page).getByRole('link')).toHaveCount(50)
  await expect(page.getByRole('button', { name: 'Sign out' })).toBeInViewport()
  await list(page).getByRole('link').last().scrollIntoViewIfNeeded()
  await expect(list(page).getByRole('link').last()).toBeInViewport()
  await expect(page.getByRole('button', { name: 'Sign out' })).toBeInViewport()
})

test('a conversation with a team has the name of the team', async ({ page }) => {
  const [team, title] = [`e2e-${randomBytes(4).toString('hex')}`, own('Hello, team')]
  await page.goto('/app/')
  await signIn(page)
  const me = (await (await page.request.get('/api/v1/me')).json()) as { person: { name: string } }
  await page.getByRole('link', { name: 'Teams', exact: true }).click()
  await page.getByRole('textbox', { name: 'Name of the new team' }).fill(team)
  await page.getByRole('button', { name: 'Create the team' }).click()
  await page.getByRole('link', { name: team, exact: true }).click()
  await page.getByRole('combobox', { name: 'Person' }).click()
  await page.getByRole('option', { name: me.person.name }).click()
  await page.getByRole('button', { name: 'Add', exact: true }).click()
  await expect(page.getByRole('combobox', { name: /^Role of / })).toHaveText('Member')

  await page.goto('/app/')
  await page.getByRole('combobox', { name: 'Agent' }).click()
  await page.getByRole('option', { name: `Team ${team}` }).click()
  await write(page, title)
  const link = list(page).getByRole('link', { name: title })
  await expect(link).toContainText(team)
  await expect(link).toHaveAttribute('href', new RegExp(`/t/${team}/[0-9a-f]{32}$`))
})
