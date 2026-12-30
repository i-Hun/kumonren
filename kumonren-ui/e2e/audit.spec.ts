import { readFile } from 'node:fs/promises'
import { createTeam, expect, joinTeam, signIn, test } from './fixtures'

// The local user is the administrator of the stand: a role given in a new team
// is in the log of that team.
test('the log of a team says who gave a role, and gives it as a file', async ({ page }) => {
  const team = `e2e-audit-${Date.now().toString(36)}`
  await page.goto('/app/')
  await signIn(page)
  await createTeam(page, team)
  await joinTeam(page)

  await page.goto(`/app/teams/${team}/members`)
  await page.getByRole('main').getByRole('link', { name: 'Action log' }).click()
  await expect(page.getByRole('combobox', { name: 'Team' })).toHaveText(`Team ${team}`)

  await page.getByRole('textbox', { name: 'Action' }).fill('role.changed')
  await page.getByRole('button', { name: 'Show', exact: true }).click()
  const rows = page.getByRole('list', { name: 'Entries' }).getByRole('listitem')
  await expect(rows).toHaveCount(1)
  await expect(rows).toContainText('Local user')
  await expect(rows).toContainText('role.changed')
  await expect(rows).toContainText(`team/${team}`)

  const downloading = page.waitForEvent('download')
  await page.getByRole('link', { name: 'Download' }).click()
  const download = await downloading
  expect(download.suggestedFilename()).toBe('audit.jsonl')
  const lines = (await readFile(await download.path(), 'utf8')).trim().split('\n')
  expect(lines.map((line) => (JSON.parse(line) as { action: string }).action)).toEqual([
    'role.changed',
  ])
})
