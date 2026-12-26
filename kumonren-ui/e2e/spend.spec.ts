import { randomBytes } from 'node:crypto'
import { readFile } from 'node:fs/promises'
import { begin, expect, test } from './fixtures'

test('a person sees what they spent, takes it as a file and sets a limit', async ({ page }) => {
  // The hub keeps the spend of other tests: these words are only of this one.
  const question = `Spend ${randomBytes(4).toString('hex')}`
  await begin(page, question)
  await expect(page.getByText(`You wrote: ${question}`)).toBeVisible()

  // The list of conversations has links with the same words.
  const menu = page.getByRole('navigation', { name: 'Main' })
  await menu.getByRole('link', { name: 'Spend', exact: true }).click()
  await expect(page.getByRole('heading', { level: 1, name: 'Spend' })).toBeVisible()
  await expect(page.getByRole('table').getByRole('link', { name: question })).toBeVisible()

  const saved = page.waitForEvent('download')
  await page.getByRole('button', { name: 'Export CSV' }).click()
  const file = await saved
  expect(file.suggestedFilename()).toBe('spend-by-conversation.csv')
  expect(await readFile(await file.path(), 'utf8')).toContain(question)

  // The limit is of every test of this person, so it is high and goes away.
  await page.getByRole('button', { name: /^Change the limit of Local user/ }).click()
  const field = page.getByRole('spinbutton', { name: /^Limit of Local user/ })
  await field.fill('1000000')
  await page.getByRole('button', { name: 'Save limit' }).click()
  await expect(page.getByText('of $1000000.00.')).toBeVisible()
  await page.getByRole('button', { name: /^Change the limit of Local user/ }).click()
  await page.getByRole('button', { name: 'Remove limit' }).click()
  await expect(page.getByText('of $1000000.00.')).toBeHidden()
  await page.waitForLoadState('networkidle')
})
