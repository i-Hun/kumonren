import { expect, signIn, test } from './fixtures'

test('a person creates a task, takes it, starts and finishes it', async ({ page }) => {
  await page.goto('/app/')
  await signIn(page)
  const me = (await (await page.request.get('/api/v1/me')).json()) as { person: { id: string } }
  const team = `e2e-${Date.now().toString(36)}`

  // Teams are made on the current pages. The local user is the administrator.
  await page.goto('/teams')
  await page.getByRole('textbox', { name: /New team/ }).fill(team)
  await page.getByRole('button', { name: 'Create team' }).click()
  await page.getByLabel('Person').selectOption(`0:${me.person.id}`)
  await page.getByRole('button', { name: 'Add', exact: true }).click()
  await expect(page.getByRole('button', { name: 'Remove' })).toBeVisible()

  await page.goto('/app/teams')
  await page.getByRole('textbox', { name: 'Name of the team' }).fill(team)
  await page.getByRole('button', { name: 'Open the board' }).click()
  await page.getByRole('textbox', { name: 'Title' }).fill('Write the report')
  await page.getByRole('textbox', { name: 'Body' }).fill('By Friday.')
  await page.getByRole('radio', { name: 'Me', exact: true }).click()
  await page.getByRole('button', { name: 'Add task' }).click()
  await page.getByRole('link', { name: 'Write the report' }).click()
  await page.getByRole('button', { name: 'Start' }).click()
  await page.getByRole('textbox', { name: 'Result' }).fill('The report is in the folder.')
  await page.getByRole('button', { name: 'Finish' }).click()
  await expect(page.getByText('done', { exact: true })).toBeVisible()
  await expect(page.getByText('The report is in the folder.')).toBeVisible()
  await page.getByRole('link', { name: `Board of ${team}` }).click()
  await expect(page.getByRole('heading', { name: 'done', exact: true })).toBeVisible()
  await page.waitForLoadState('networkidle')
})
