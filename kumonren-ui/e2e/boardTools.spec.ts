import type { Locator, Page } from '@playwright/test'
import { readable } from './axe'
import { expect, signIn, test } from './fixtures'

const column = (page: Page, lane: string) => page.locator(`[data-column="${lane}"]`)
const box = (page: Page, title: string) =>
  page.getByRole('checkbox', { name: `Select card ${title}`, exact: true })
/** What hides and shows with the checkbox: its hit area. */
const area = (page: Page, title: string) => page.locator('label').filter({ has: box(page, title) })

/** Own cards on the personal board, which then shows only them. */
async function ownCards(page: Page, count: number) {
  await page.goto('/app/')
  // Not `signIn`: on a phone "Sign out" is inside the closed menu.
  await page.getByLabel('Local access token').fill(process.env.E2E_TOKEN!)
  await page.getByRole('button', { name: 'Sign in' }).click()
  await expect(page.getByRole('heading', { name: 'What should the agent do?' })).toBeVisible()
  const mark = `pick-${Date.now().toString(36)}`
  const titles = Array.from({ length: count }, (_, index) => `Card ${index + 1} ${mark}`)
  await page.goto('/app/board?view=table')
  for (const title of titles) {
    await page.getByRole('textbox', { name: 'Title' }).fill(title)
    await page.getByRole('radio', { name: 'Me' }).click()
    if (title === titles[0]) {
      await page.getByRole('combobox', { name: 'New priority' }).click()
      await page.getByRole('option', { name: 'Urgent', exact: true }).click()
    }
    await page.getByRole('button', { name: 'Add task', exact: true }).click()
    await expect(page.getByRole('link', { name: title, exact: true })).toBeVisible()
  }
  await page.goto(`/app/board?q=${mark}`)
  await expect(box(page, titles[0]!)).toBeAttached()
  return titles
}

const twoCards = async (page: Page) => (await ownCards(page, 2)) as [string, string]
const bulkBar = (page: Page) => page.getByRole('region', { name: 'Bulk actions' })

async function expectAboveBar(page: Page, element: Locator) {
  const [one, bar] = await Promise.all([element.boundingBox(), bulkBar(page).boundingBox()])
  expect(one!.y + one!.height).toBeLessThanOrEqual(bar!.y)
}

test('filters stay in the address, and a bulk action names the card that refused', async ({
  page,
  refusals: expected,
}) => {
  await page.goto('/app/')
  await signIn(page)
  const mark = `bulk-${Date.now().toString(36)}`
  const finished = `Finished ${mark}`
  const open = `Open ${mark}`
  await page.goto('/app/board?view=table')
  for (const title of [finished, open]) {
    await page.getByRole('textbox', { name: 'Title' }).fill(title)
    await page.getByRole('radio', { name: 'Me' }).click()
    await page.getByRole('button', { name: 'Add task', exact: true }).click()
    await expect(page.getByRole('link', { name: title, exact: true })).toBeVisible()
  }

  const search = page.getByRole('textbox', { name: 'Search cards' })
  await search.fill(mark)
  await expect(page).toHaveURL(new RegExp(`q=${mark}`))
  await page.reload()
  await expect(search).toHaveValue(mark)
  await page.getByRole('button', { name: 'Board', exact: true }).click()
  await expect(page).toHaveURL(new RegExp(`q=${mark}`))
  await expect(page.getByRole('link', { name: open, exact: true })).toBeVisible()

  const choose = async (action: string) => {
    await page.getByRole('combobox', { name: 'Action for selected cards' }).click()
    await page.getByRole('option', { name: action, exact: true }).click()
  }
  const done = column(page, 'done').getByRole('link', { name: finished })
  const bar = page.getByRole('region', { name: 'Bulk actions' })
  await expect(bar).toHaveCount(0)
  await box(page, finished).click()
  await expect(bar).toContainText('1 card selected')
  await choose('Move to Running')
  await bar.getByRole('button', { name: 'Apply' }).click()
  await expect(column(page, 'running').getByRole('link', { name: finished })).toBeVisible()
  await expect(bar).toHaveCount(0)
  await box(page, finished).click()
  await choose('Move to Done')
  await page.getByRole('textbox', { name: 'Result or note' }).fill('Counted.')
  await bar.getByRole('button', { name: 'Apply' }).click()
  await expect(done).toBeVisible()

  // A done card cannot be cancelled; the other one still is.
  const link = await done.getAttribute('href')
  expected.push(`409 /api/v1/board/${link!.split('/').pop()}/actions`)
  await box(page, finished).click()
  await bar.getByRole('button', { name: 'Select all' }).click()
  await expect(bar).toContainText('2 cards selected')
  await choose('Cancel cards')
  await bar.getByRole('button', { name: 'Apply' }).click()
  await expect(bar).toContainText('1 card refused')
  await expect(box(page, finished)).toBeChecked()
  await expect(box(page, finished)).toHaveAccessibleDescription(/\S/)
  await expect(page.getByRole('link', { name: open, exact: true })).toHaveCount(0)
  await expect(done).toBeVisible()
  await readable(page, 'board with the bulk bar and a refused card')
  await bar.getByRole('button', { name: 'Clear', exact: true }).click()
  await expect(bar).toHaveCount(0)

  await search.fill(`nothing ${mark}`)
  await expect(page.getByText('No card matches the filters.')).toBeVisible()
  await page.getByRole('button', { name: 'Clear filters' }).click()
  await expect(page).not.toHaveURL(/q=/)
})

test('a checkbox waits for the mouse or the keyboard, and selects without opening', async ({
  page,
}) => {
  const [first, second] = await twoCards(page)
  // A priority badge does not push the checkbox into the padding of its card.
  const inset = (title: string) =>
    area(page, title).evaluate(
      (label) =>
        label.closest('[data-id]')!.getBoundingClientRect().right -
        label.getBoundingClientRect().right,
    )
  expect(await inset(first)).toBe(await inset(second))

  await page.mouse.move(0, 0)
  await expect(area(page, first)).toHaveCSS('opacity', '0')
  await page.getByRole('link', { name: first, exact: true }).hover()
  await expect(area(page, first)).toHaveCSS('opacity', '1')
  await expect(area(page, second)).toHaveCSS('opacity', '0')

  await page.mouse.move(0, 0)
  await box(page, second).focus()
  await expect(area(page, second)).toHaveCSS('opacity', '1')
  await page.keyboard.press('Space')
  await expect(box(page, second)).toBeChecked()
  // One selected card shows the checkboxes of all.
  await expect(area(page, first)).toHaveCSS('opacity', '1')

  await box(page, first).click()
  await expect(box(page, first)).toBeChecked()
  await expect(page).not.toHaveURL(/\/board\/[^?]/)
  await expect(page.getByRole('dialog')).toHaveCount(0)

  await page.getByRole('link', { name: first, exact: true }).click()
  await expect(page.getByRole('dialog')).toBeVisible()
  await page.keyboard.press('Escape')
  await expect(page.getByRole('dialog')).toHaveCount(0)

  // A press on the checkbox that moves away drags nothing.
  await box(page, first).hover()
  await page.mouse.down()
  await column(page, 'running').hover()
  await page.mouse.up()
  await expect(column(page, 'running').getByRole('link', { name: first })).toHaveCount(0)

  await page.getByLabel(`Drag ${first}`, { exact: true }).dragTo(column(page, 'running'))
  await expect(column(page, 'running').getByRole('link', { name: first })).toBeVisible()
  await expect(box(page, first)).toBeChecked()
})

test.describe('with more cards than the screen holds', () => {
  test.use({ viewport: { width: 1280, height: 600 } })

  test('the bar hides neither the last card nor what has the focus', async ({ page }) => {
    const titles = await ownCards(page, 6)
    const list = page.locator('[data-column]').filter({ hasText: titles[0] })
    const last = list.locator('[data-id]').last()
    await box(page, titles[0]!).click()
    await expect(bulkBar(page)).toBeVisible()

    await list.evaluate((element) => element.scrollTo(0, element.scrollHeight))
    await expectAboveBar(page, last)

    await list.evaluate((element) => element.scrollTo(0, 0))
    await list.locator('[data-id]').nth(-2).getByRole('link').focus()
    // The menu, the checkbox and the title of the last card.
    for (const role of ['button', 'checkbox', 'link'] as const) {
      await page.keyboard.press('Tab')
      const focused = last.getByRole(role)
      await expect(focused).toBeFocused()
      await expectAboveBar(page, focused)
    }
  })

  test.describe('and hardly any height', () => {
    test.use({ viewport: { width: 844, height: 390 } })

    test('the bar is one row', async ({ page }) => {
      const [first] = await twoCards(page)
      await box(page, first).click()
      expect((await bulkBar(page).boundingBox())!.height).toBeLessThan(70)
    })
  })
})

test.describe('on a phone', () => {
  test.use({ viewport: { width: 390, height: 844 }, hasTouch: true, isMobile: true })

  test('checkboxes show without hover, and a tap selects', async ({ page }) => {
    const [first, second] = await twoCards(page)
    for (const title of [first, second]) await expect(area(page, title)).toHaveCSS('opacity', '1')
    await box(page, first).tap()
    await expect(box(page, first)).toBeChecked()
    await expect(page.getByRole('dialog')).toHaveCount(0)
    await expect(page.getByRole('region', { name: 'Bulk actions' })).toBeInViewport({ ratio: 1 })
  })
})

test('a file on a card is kept, listed, downloaded and named in the history', async ({ page }) => {
  await page.goto('/app/')
  await signIn(page)
  const title = `Notes ${Date.now().toString(36)}`
  await page.goto('/app/board?view=table')
  await page.getByRole('textbox', { name: 'Title' }).fill(title)
  await page.getByRole('radio', { name: 'Me' }).click()
  await page.getByRole('button', { name: 'Add task', exact: true }).click()
  await page.getByRole('link', { name: title, exact: true }).click()

  await page.getByLabel('Files to attach').setInputFiles({
    name: 'notes.txt',
    mimeType: 'text/plain',
    buffer: Buffer.from('Kazan'),
  })
  const file = page.getByRole('list', { name: 'Files of the card' }).getByRole('link')
  await expect(file).toContainText('notes.txt')
  const download = page.waitForEvent('download')
  await file.click()
  expect((await download).suggestedFilename()).toBe('notes.txt')
  await page.reload()
  await expect(file).toContainText('notes.txt')
  await expect(page.getByRole('list', { name: 'History of the card' })).toContainText('create')
})
