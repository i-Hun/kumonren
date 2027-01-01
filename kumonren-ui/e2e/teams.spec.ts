import { createTeam, expect, joinTeam, signIn, test } from './fixtures'

// The local user is the administrator of the stand, and nobody else signs in.
test('a stale removal cannot undo a role change in another tab', async ({ page, refusals }) => {
  const team = `e2e-teams-${Date.now().toString(36)}`
  await page.goto('/app/')
  await signIn(page)

  await createTeam(page, team)
  await expect(page.getByText('Nobody is in this team.')).toBeVisible()

  await joinTeam(page)
  const role = page.getByRole('combobox', { name: /^Role of / })

  const other = await page.context().newPage()
  await other.goto(page.url())
  const otherRole = other.getByRole('combobox', { name: /^Role of / })
  await otherRole.click()
  await other.getByRole('option', { name: 'Lead' }).click()
  await expect(otherRole).toHaveText('Lead')
  await other.close()

  refusals.push(`409 /api/v1/teams/${team}/members/local`)
  await page.getByRole('button', { name: /^Remove / }).click()
  await expect(page.getByRole('alert')).toHaveText(
    'Somebody changed this role meanwhile. Look again, then repeat your change.',
  )
  await expect(role).toHaveText('Lead')
  await expect(page.getByText(/ a lead$/)).toBeVisible()
  await page.getByRole('button', { name: /^Remove / }).click()
  await expect(page.getByText('Nobody is in this team.')).toBeVisible()
  await expect(page.getByText(/ removed /)).toBeVisible()
})

test('a team lead can turn critical confirmations off and back on', async ({ page }) => {
  const team = `e2e-critical-${Date.now().toString(36)}`
  await page.goto('/app/')
  await signIn(page)
  await createTeam(page, team)
  await joinTeam(page)

  const role = page.getByRole('combobox', { name: /^Role of / })
  await role.click()
  await page.getByRole('option', { name: 'Lead' }).click()
  await expect(role).toHaveText('Lead')
  await page.getByRole('main').getByRole('link', { name: 'Team home', exact: true }).click()

  const asks = page.getByRole('switch', { name: 'Ask before a critical action' })
  await expect(asks).toBeEnabled()
  await expect(asks).toBeChecked()
  await asks.click()
  await expect(asks).not.toBeChecked()
  await page.reload()
  await expect(asks).toBeEnabled()
  await expect(asks).not.toBeChecked()
  await asks.click()
  await expect(asks).toBeEnabled()
  await expect(asks).toBeChecked()
})

// compose.yaml gives the hub the settings of a Mattermost that nobody answers.
test('a code to link Mattermost is given and the link is taken away', async ({ page }) => {
  await page.goto('/app/')
  await signIn(page)
  await page.getByRole('link', { name: 'Mattermost' }).click()
  await page.getByRole('button', { name: 'Get a code' }).click()
  await expect(page.getByRole('code')).toHaveText(/^link \S+$/)
  await page.getByRole('button', { name: 'Unlink' }).click()
  await expect(page.getByRole('status')).toHaveText('Your Mattermost account is not linked.')
})

test('an administrator sets and resets the hosts of a team', async ({ page }) => {
  const team = `e2e-hosts-${Date.now().toString(36)}`
  await page.goto('/app/')
  await signIn(page)
  await createTeam(page, team)
  await expect(page.getByText('As for the company.')).toBeVisible()

  const hosts = page.getByRole('textbox', { name: 'Hosts, with commas between them' })
  await hosts.fill('mirror.example.com, pypi.org')
  await page.getByRole('button', { name: 'Save the hosts' }).click()
  await expect(page.getByText('Now: mirror.example.com, pypi.org')).toBeVisible()
  await page.getByRole('button', { name: 'Reset the list' }).click()
  await expect(page.getByText('As for the company.')).toBeVisible()
})
