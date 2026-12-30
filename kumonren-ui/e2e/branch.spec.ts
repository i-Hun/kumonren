import { randomBytes } from 'node:crypto'
import { begin, expect, test, write } from './fixtures'

test('branch from an answer and then from a copied message', async ({ page }, testInfo) => {
  const tag = randomBytes(4).toString('hex')
  const first = `First path ${tag}`
  const later = `Discarded path ${tag}`
  const replyProbe = `Check reply branch history ${tag}`
  const messageProbe = `Check message branch history ${tag}`
  const history = page.getByRole('region')
  const message = (text: string) => history.getByText(text, { exact: true })
  const userAction = page.getByRole('button', { name: 'Branch from this message', exact: true })
  const assistantAction = page.getByRole('button', { name: 'Branch from this reply', exact: true })
  const dialog = page.getByRole('dialog', { name: 'Branch conversation' })
  const confirm = dialog.getByRole('button', { name: 'Create branch' })

  await begin(page, first)
  await expect(message(`You wrote: ${first}`)).toBeVisible()
  await expect(assistantAction).toHaveCount(1)
  const original = page.url()
  await write(page, later)
  await expect(message(`You wrote: ${later}`)).toBeVisible()
  await expect(assistantAction).toHaveCount(2)

  await assistantAction.first().focus()
  await page.keyboard.press('Enter')
  await expect(dialog.getByText(/does not rewind sandbox files/i)).toBeVisible()
  await page.screenshot({ path: testInfo.outputPath('branch-confirmation.png') })
  await page.keyboard.press('Escape')
  await expect(dialog).toBeHidden()
  await expect(assistantAction.first()).toBeFocused()
  await page.keyboard.press('Enter')
  await confirm.press('Enter')
  await expect(page).not.toHaveURL(original)
  await expect(dialog).toBeHidden()
  await expect(message(`You wrote: ${first}`)).toBeVisible()
  await expect(message(later)).toHaveCount(0)
  await expect(message(`You wrote: ${later}`)).toHaveCount(0)
  await page.screenshot({ path: testInfo.outputPath('branch-created.png') })
  const branch = page.url()
  await page.reload()
  await expect(message(`You wrote: ${first}`)).toBeVisible()
  await write(page, replyProbe)
  await expect(message('Branch history matches.')).toBeVisible()
  await expect(assistantAction).toHaveCount(2)

  await userAction.first().click()
  await confirm.click()
  await expect(page).not.toHaveURL(branch)
  await expect(dialog).toBeHidden()
  await page.reload()
  await expect(message(first)).toBeVisible()
  await expect(message(`You wrote: ${first}`)).toHaveCount(0)
  await expect(assistantAction).toHaveCount(0)
  await expect(history.getByText(/^Queued:/)).toHaveCount(0)
  await write(page, messageProbe)
  await expect(message('Branch history matches.')).toBeVisible()

  await page.goto(original)
  await expect(message(`You wrote: ${first}`)).toBeVisible()
  await expect(message(`You wrote: ${later}`)).toBeVisible()
  await expect(message(replyProbe)).toHaveCount(0)
  await expect(message(messageProbe)).toHaveCount(0)
})
