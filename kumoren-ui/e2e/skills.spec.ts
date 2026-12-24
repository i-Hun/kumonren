import { expect, signIn, test } from './fixtures'

const name = `e2e-${Date.now().toString(36)}`
// The skill is not there before its first draft, and not in use before the end.
test.use({
  refusals: ['401 /api/v1/me', `404 /api/v1/skills/${name}`, `404 /api/v1/skills/${name}/history`],
})

test('a person writes a skill, reviews it and puts it in use', async ({ page }) => {
  await page.goto('/app/')
  await signIn(page)
  await page.getByRole('link', { name: 'Skills', exact: true }).click()
  await page.getByRole('textbox', { name: 'Name of the new skill' }).fill(name)
  await page.getByRole('button', { name: 'Write it' }).click()
  await page.getByRole('button', { name: 'Save draft' }).click()
  await expect(page.getByRole('status')).toHaveText('Saved.')
  await page.getByRole('button', { name: 'Send to review' }).click()
  await page.getByRole('button', { name: 'Publish' }).click()
  await expect(page.getByRole('status')).toHaveText('Published.')
  await page.getByRole('link', { name: 'Back to the skill' }).click()
  await page.getByRole('button', { name: 'Put in use' }).click()
  await expect(page.getByRole('heading', { name: 'In use: version 1' })).toBeVisible()

  await page.getByRole('link', { name: 'Skills', exact: true }).click()
  await expect(page.getByRole('link', { name }).first()).toBeVisible()
  await page.getByRole('link', { name: 'Proposed changes' }).click()
  await expect(page.getByRole('heading', { name: 'Proposed changes' })).toBeVisible()
  await page.waitForLoadState('networkidle')
})
