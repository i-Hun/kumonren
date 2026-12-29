import type { Page } from '@playwright/test'
import { expect, joinNewTeam, signIn, test } from './fixtures'

const lane = (page: Page, name: string) => page.getByRole('region', { name, exact: true })
const grip = (page: Page, title: string) => page.getByLabel(`Drag ${title}`, { exact: true })

async function create(page: Page, title: string, who = 'Me') {
  await lane(page, 'To do').getByRole('button', { name: 'Add to To do' }).click()
  await page.getByRole('textbox', { name: 'Title' }).fill(title)
  await page.getByRole('radio', { name: who, exact: true }).click()
  await page.getByRole('button', { name: 'Add task', exact: true }).click()
  await expect(lane(page, 'To do').getByRole('link', { name: title })).toBeVisible()
}

test.beforeEach(async ({ page }) => {
  const team = `moves-${Date.now().toString(36)}`
  await page.goto('/app/')
  await signIn(page)
  await joinNewTeam(page, team)
  await page.goto(`/app/teams/${team}/board`)
})

test('drag a ready task to start it, then finish with a result from the keyboard', async ({
  page,
}) => {
  await create(page, 'Read minutes')
  const running = lane(page, 'Running')
  await grip(page, 'Read minutes').dragTo(running.getByRole('list'))
  await expect(running.getByRole('link', { name: 'Read minutes' })).toBeVisible()
  await running.getByRole('button', { name: 'Move Read minutes' }).press('Enter')
  await page.getByRole('menuitem', { name: /Finish/ }).press('Enter')
  const dialog = page.getByRole('dialog')
  await expect(dialog.getByRole('button', { name: 'Finish' })).toBeDisabled()
  await dialog.getByRole('textbox', { name: 'Result' }).fill('Checked')
  await dialog.getByRole('button', { name: 'Finish' }).press('Enter')
  await expect(lane(page, 'Done').getByText('Read minutes')).toBeVisible()
})

test('a late idle response cannot put a started card back in To do', async ({ page }) => {
  await create(page, 'Archive')
  const held = Promise.withResolvers<undefined>()
  const resume = Promise.withResolvers<undefined>()
  await page.route('**/board', async (route) => {
    if (route.request().headers()['x-unattended'] !== '1') return route.continue()
    const response = await route.fetch()
    held.resolve(undefined)
    await resume.promise
    await route.fulfill({ response })
  })
  await held.promise
  const running = lane(page, 'Running')
  await grip(page, 'Archive').dragTo(running.getByRole('list'))
  await expect(running.getByRole('link')).toHaveText(['Archive'])
  const late = page.waitForResponse(
    (response) =>
      response.url().endsWith('/board') && response.request().headers()['x-unattended'] === '1',
  )
  resume.resolve(undefined)
  await (await late).finished()
  await page.evaluate(() => {
    const paint = Promise.withResolvers<number>()
    requestAnimationFrame(() => requestAnimationFrame(paint.resolve))
    return paint.promise
  })
  await expect(running.getByRole('link')).toHaveText(['Archive'])
  await expect(lane(page, 'To do').getByRole('link')).toHaveCount(0)
})

test('a concurrent reassignment refuses the real start and restores the card with a reason', async ({
  page,
  refusals,
}) => {
  await create(page, 'Collect figures')
  const link = page.getByRole('link', { name: 'Collect figures' })
  const other = await page.context().newPage()
  await other.goto((await link.getAttribute('href'))!)
  await other.getByRole('radio', { name: 'Nobody' }).click()
  await page.route('**/board/*/actions', async (route) => {
    refusals.push(`409 ${new URL(route.request().url()).pathname}`)
    const assigned = other.waitForResponse('**/board/*/actions')
    await other.getByRole('button', { name: 'Assign', exact: true }).click()
    expect((await assigned).ok()).toBe(true)
    await route.continue()
  })
  await grip(page, 'Collect figures').dragTo(lane(page, 'Running').getByRole('list'))
  await expect(page.getByRole('alert')).toContainText('The task does not allow this as it is now.')
  await expect(lane(page, 'To do')).toContainText('nobody')
  await expect(lane(page, 'To do').getByRole('link')).toHaveText(['Collect figures'])
  await expect(lane(page, 'Running').getByRole('link')).toHaveCount(0)
  await other.close()
})

test('a relative drag survives reload; keyboard moves persist too', async ({ page }) => {
  await create(page, 'First')
  await create(page, 'Second')
  const titles = lane(page, 'To do').getByRole('link')
  await expect(titles).toHaveText(['First', 'Second'])
  await grip(page, 'Second').dragTo(lane(page, 'To do').getByRole('listitem').first(), {
    targetPosition: { x: 30, y: 3 },
  })
  await expect(titles).toHaveText(['Second', 'First'])
  await page.reload()
  await expect(titles).toHaveText(['Second', 'First'])
  await page.getByRole('button', { name: 'Move First' }).press('Enter')
  await page.getByRole('menuitem', { name: 'Move up' }).press('Enter')
  await expect(titles).toHaveText(['First', 'Second'])
  await page.reload()
  await expect(titles).toHaveText(['First', 'Second'])
})

test('a lost order receipt does not swallow the same move after an inverse', async ({ page }) => {
  await create(page, 'First')
  await create(page, 'Second')
  const titles = lane(page, 'To do').getByRole('link')
  await page.route(
    '**/board/*/order',
    async (route) => {
      const committed = await route.fetch()
      expect(committed.ok()).toBe(true)
      // The hub committed, but the JSON receipt was cut off in transit.
      await route.fulfill({ status: 200, contentType: 'application/json', body: '{' })
    },
    { times: 1 },
  )
  for (const direction of ['up', 'down', 'up']) {
    await page.getByRole('button', { name: 'Move Second' }).click()
    await page.getByRole('menuitem', { name: `Move ${direction}` }).click()
    await expect(titles).toHaveText(direction === 'up' ? ['Second', 'First'] : ['First', 'Second'])
  }
  await page.reload()
  await expect(titles).toHaveText(['Second', 'First'])
})

test('only unfinished parents hold a card, but the links stay available', async ({ page }) => {
  await create(page, 'Research')
  await create(page, 'Write')
  const todo = lane(page, 'To do')
  await todo.getByRole('button', { name: 'Add to To do' }).click()
  await page.getByRole('textbox', { name: 'Title' }).fill('Publish')
  for (const name of ['Research', 'Write'])
    await page.getByRole('checkbox', { name, exact: true }).click()
  await page.getByRole('button', { name: 'Add task', exact: true }).click()
  const child = todo.getByRole('listitem').filter({ hasText: 'Publish' })
  await expect(child).toContainText('Waits for:')
  const panel = page.getByRole('dialog')
  async function finish(name: string) {
    await todo.getByRole('link', { name }).click()
    await panel.getByRole('button', { name: 'Start', exact: true }).click()
    await panel.getByRole('textbox', { name: 'Result' }).fill('Finished')
    await panel.getByRole('button', { name: 'Finish' }).click()
    await expect(panel.getByText('done', { exact: true })).toBeVisible()
    await page.keyboard.press('Escape')
    await expect(panel).toBeHidden()
  }
  await finish('Research')
  await expect(child.getByText('Waits for: Write', { exact: true })).toBeVisible()
  await child.getByRole('link').click()
  await expect(panel.getByRole('button', { name: 'Stop waiting for Research' })).toBeVisible()
  await page.keyboard.press('Escape')
  await expect(panel).toBeHidden()
  await finish('Write')
  await expect(child).toContainText('ready')
  await expect(child).not.toContainText('Waits for:')
})

test('a disabled target cannot steal a waiting card', async ({ page }) => {
  await create(page, 'Waiting', 'Nobody')
  const blocked = lane(page, 'Blocked')
  await grip(page, 'Waiting').hover()
  await page.mouse.down()
  await page.mouse.move(520, 240, { steps: 8 })
  await expect(blocked).toHaveAttribute('aria-disabled', 'true')
  await expect(blocked.getByText('Move unavailable')).toBeVisible()
  await blocked.getByRole('list').hover()
  await page.mouse.up()
  await expect(lane(page, 'To do').getByRole('link')).toHaveText(['Waiting'])
  await expect(blocked.getByRole('link')).toHaveCount(0)
})

test('a phone opens a card without losing board scroll or a draft on refresh', async ({ page }) => {
  await page.setViewportSize({ width: 360, height: 740 })
  await create(page, 'Notes')
  const columns = page.getByRole('group', { name: 'Task columns' })
  const before = await columns.evaluate((el) => {
    el.scrollBy(26, 0)
    return el.scrollLeft
  })
  expect(before).toBeGreaterThan(0)
  await page.getByRole('link', { name: 'Notes' }).click()
  const panel = page.getByRole('dialog')
  await panel.getByRole('button', { name: 'Start', exact: true }).click()
  const result = panel.getByRole('textbox', { name: 'Result' })
  await result.fill('In progress')
  await page.waitForResponse(
    (response) =>
      response.url().endsWith('/board') && response.request().headers()['x-unattended'] === '1',
  )
  await expect(result).toHaveValue('In progress')
  await page.keyboard.press('Escape')
  await expect(panel).toBeHidden()
  await expect.poll(() => columns.evaluate((el) => el.scrollLeft)).toBe(before)
})

test('dragging the agent asks before any billable request', async ({ page }) => {
  await create(page, 'Check totals', 'The agent')
  const actions: string[] = []
  page.on('request', (request) => {
    if (request.url().endsWith('/actions')) actions.push(request.postDataJSON().action)
  })
  await grip(page, 'Check totals').dragTo(lane(page, 'Running').getByRole('list'))
  const dialog = page.getByRole('dialog')
  await expect(dialog).toContainText(/budget/)
  await dialog.getByRole('button', { name: 'Cancel' }).click()
  await expect(lane(page, 'To do').getByText('Check totals')).toBeVisible()
  expect(actions).toEqual([])
})
