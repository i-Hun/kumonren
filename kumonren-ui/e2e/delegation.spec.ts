import { readable } from './axe'
import { expect, joinNewTeam, signIn, test } from './fixtures'

test('the screen of a lead task shows its executors and directs them', async ({ page }) => {
  test.setTimeout(240_000)
  await page.goto('/app/')
  await signIn(page)
  const team = `split-${Date.now().toString(36)}`
  await joinNewTeam(page, team)
  await page.goto(`/app/teams/${team}/board?view=table#tasks`)
  await page.getByRole('textbox', { name: 'Title' }).fill('Check the year')
  await page.getByRole('textbox', { name: 'Body' }).fill('Divide the yearly check.')
  await page.getByRole('radio', { name: 'The agent', exact: true }).click()
  await page.getByRole('button', { name: 'Add task', exact: true }).click()
  await page.getByRole('link', { name: 'Check the year' }).first().click()
  await page.getByRole('combobox', { name: 'Card model', exact: true }).click()
  await page.getByRole('option', { name: 'synthetic-model', exact: true }).click()
  await page.getByRole('button', { name: 'Save model' }).click()
  await page.getByRole('button', { name: 'Start', exact: true }).click()
  await page.getByRole('button', { name: 'Start agent' }).click()

  const rows = page.getByRole('list', { name: 'Executors' }).getByRole('article')
  await expect(rows).toHaveCount(2, { timeout: 60_000 })
  await expect(page.getByText('Waits for its executors')).toBeVisible()
  const counting = rows.filter({ hasText: 'Count the orders' })
  const note = rows.filter({ hasText: 'Read the note' })
  // A partial result while the sibling has already finished.
  await expect(counting.getByText('Counted half of the orders.')).toBeVisible({ timeout: 60_000 })
  await expect(counting.getByText('Waits for your answer')).toBeVisible({ timeout: 60_000 })
  await expect(note.getByText('done', { exact: true })).toBeVisible({ timeout: 60_000 })
  await expect(note.getByText('100 in, 10 out')).toBeVisible()
  await readable(page, 'split work')

  // Reconnect: the screen is rebuilt from the hub.
  await page.reload()
  await expect(rows).toHaveCount(2)
  await counting.getByRole('textbox').fill('Stop at one hundred.')
  await counting.getByRole('button', { name: 'Send' }).click()
  await expect(counting.getByRole('textbox')).toHaveValue('')
  await counting.getByRole('button', { name: 'Stop Count the orders' }).click()
  await expect(counting.getByText('stopped', { exact: true })).toBeVisible({ timeout: 60_000 })

  await counting.getByRole('textbox', { name: 'Continue Count the orders' }).fill('Go on.')
  await counting.getByRole('button', { name: 'Continue', exact: true }).click()
  await expect(counting.getByText(/Continued by you/)).toBeVisible()

  await page.setViewportSize({ width: 390, height: 844 })
  await expect(rows).toHaveCount(2)
  const overflow = await page.evaluate(
    () => document.documentElement.scrollWidth - window.innerWidth,
  )
  expect(overflow).toBeLessThanOrEqual(0)
  await readable(page, 'split work on a phone')
  await page.screenshot({ path: 'test-results/delegation-phone.png', fullPage: true })
  await page.setViewportSize({ width: 1280, height: 900 })
  await page.screenshot({ path: 'test-results/delegation-desktop.png', fullPage: true })
})
