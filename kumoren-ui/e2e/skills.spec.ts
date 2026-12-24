import { readFileSync } from 'node:fs'
import { expect, test } from './clean'

// A skill that is not in use yet is not found.
test.use({ mayBeMissing: true })

/** The token of the hub that `deploy/compose/up.sh` started. */
function token(): string {
  const env = readFileSync(new URL('../../deploy/compose/.env', import.meta.url), 'utf8')
  return /^KUMOREN_TOKEN=(.+)$/m.exec(env)![1]!
}

test('a person writes a skill, reviews it and puts it in use', async ({ page }) => {
  const signedIn = await page.request.post('/api/v1/browser-session', { data: { token: token() } })
  expect(signedIn.ok()).toBe(true)
  const name = `e2e-${Date.now().toString(36)}`

  await page.goto('/app/skills')
  await page.getByRole('textbox', { name: 'Name of the new skill' }).fill(name)
  await page.getByRole('button', { name: 'Write it' }).click()
  await page.getByRole('button', { name: 'Save draft' }).click()
  await expect(page.getByRole('status')).toHaveText('Saved.')
  await page.getByRole('button', { name: 'Send the saved draft to review' }).click()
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
