import { fileURLToPath } from 'node:url'
import { expect, type Page, test } from '@playwright/test'
import { signIn, write } from '../../e2e/fixtures'

const picture = async (page: Page, name: string) => {
  await page.mouse.move(0, 0)
  await page.waitForTimeout(600)
  const path = fileURLToPath(new URL(`../../.data/site/screens/${name}.png`, import.meta.url))
  await page.screenshot({ path, animations: 'disabled' })
}

async function add(page: Page, title: string, body: string, who: 'Me' | 'The agent') {
  await page.getByRole('textbox', { name: 'Title' }).fill(title)
  await page.getByRole('textbox', { name: 'Body' }).fill(body)
  await page.getByRole('radio', { name: who, exact: true }).click()
  if (who === 'The agent') {
    await page.getByRole('combobox', { name: 'Card model' }).click()
    await page.getByRole('option', { name: 'example-model', exact: true }).click()
  }
  await page.getByRole('button', { name: 'Add task', exact: true }).click()
  await expect(page.getByRole('link', { name: title, exact: true })).toBeVisible()
}

test('take the pictures', async ({ page }) => {
  await page.goto('/app/')
  await signIn(page)

  await write(page, 'Which pages of the docs site have dead links?')
  await expect(page.getByRole('cell', { name: 'Guides' })).toBeVisible()
  await expect(page.getByRole('status')).toHaveText('Ready')
  await write(page, 'Tell the company that the docs have a new address.')
  await expect(page.getByRole('button', { name: 'Approve', exact: true })).toBeVisible()
  // The list of conversations asks the hub less often than the open one.
  await expect(page.getByRole('heading', { name: 'Waiting for you 1' })).toBeVisible()
  await picture(page, 'conversation')

  await page.goto('/app/board?view=table')
  await add(page, 'List the old pages', 'Every page that nobody opened this year.', 'The agent')
  await add(page, 'Check every link', 'Look for links that lead nowhere.', 'The agent')
  await add(page, 'Translate the guide', 'Into German, the install page first.', 'The agent')
  await add(page, 'Renew the domain', 'It ends in January.', 'Me')
  await add(page, 'Fix the search page', 'It shows no result for words in code.', 'Me')
  await page.goto('/app/board')
  await expect(page.getByRole('region', { name: 'Review' }).getByRole('listitem')).toHaveCount(3)
  await page.getByRole('link', { name: 'List the old pages', exact: true }).click()
  await page.getByRole('dialog').getByRole('button', { name: 'Accept', exact: true }).click()
  // Wide enough for every column.
  await page.setViewportSize({ width: 1880, height: 900 })
  await page.goto('/app/board')
  await expect(page.getByRole('region', { name: 'Done' }).getByRole('listitem')).toHaveCount(1)
  await picture(page, 'board')
  await page.setViewportSize({ width: 1440, height: 900 })

  await page.goto('/app/agents')
  await page.getByRole('combobox', { name: 'Start from' }).click()
  await page.getByRole('option', { name: 'coder' }).click()
  await page.getByRole('button', { name: 'Write it' }).click()
  await expect(page.getByRole('textbox', { name: 'Text of AGENT.md' })).toHaveValue(/name: coder/)
  await picture(page, 'agent')
})
