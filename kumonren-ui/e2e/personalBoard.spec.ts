import { expect, signIn, test } from './fixtures'

test('a running personal card uses a correction and finishes with the answer from its thread', async ({
  page,
}) => {
  await page.goto('/app/')
  await signIn(page)
  await page.goto('/app/board?view=table')
  const title = `Store orders ${Date.now().toString(36)}`
  await page.getByRole('textbox', { name: 'Title' }).fill(title)
  await page.getByRole('textbox', { name: 'Body' }).fill('Draft the Samara orders report.')
  await page.getByRole('radio', { name: 'The agent' }).click()
  await page.getByRole('combobox', { name: 'Card model' }).click()
  await page.getByRole('option', { name: 'synthetic-model', exact: true }).click()
  await page.getByRole('button', { name: 'Add task', exact: true }).click()
  await page.getByRole('link', { name: title, exact: true }).click()

  await page.getByRole('textbox', { name: 'Comment', exact: true }).fill('Use Kazan instead.')
  await expect(page.getByText(/Latest run of the agent: running/)).toBeVisible()
  await page.getByRole('button', { name: 'Add comment' }).click()
  await expect(page.getByText('Read by the agent', { exact: true })).toBeVisible({
    timeout: 25_000,
  })
  await expect(page.getByText(/Which month\?\s+Options:/)).toBeVisible()
  await page.getByRole('textbox', { name: 'Answer', exact: true }).fill('December')
  await page.getByRole('button', { name: 'Answer and continue' }).click()

  const attempt = page.getByRole('article').filter({ hasText: 'Revision' })
  await expect(attempt).toContainText('Orders for Kazan in December.')
  await page.getByRole('button', { name: 'Accept', exact: true }).click()
  await expect(page.getByText('done', { exact: true })).toBeVisible()
  await expect(attempt).toContainText('accepted')
})
