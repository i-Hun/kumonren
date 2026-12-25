import { expect, signIn, test } from './fixtures'

// The local user is the administrator of the stand, and nobody else signs in.
test('a stale removal cannot undo a role change in another tab', async ({ page, refusals }) => {
  const team = `e2e-teams-${Date.now().toString(36)}`
  await page.goto('/app/')
  await signIn(page)
  const me = (await (await page.request.get('/api/v1/me')).json()) as { person: { name: string } }

  await page.getByRole('link', { name: 'Teams', exact: true }).click()
  await page.getByRole('textbox', { name: 'Name of the new team' }).fill(team)
  await page.getByRole('button', { name: 'Create the team' }).click()
  await page.getByRole('link', { name: team, exact: true }).click()
  await expect(page.getByText('Nobody is in this team.')).toBeVisible()

  await page.getByRole('combobox', { name: 'Person' }).click()
  await page.getByRole('option', { name: me.person.name }).click()
  await page.getByRole('button', { name: 'Add', exact: true }).click()
  const role = page.getByRole('combobox', { name: /^Role of / })
  await expect(role).toHaveText('Member')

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
  await page.getByRole('link', { name: 'Teams', exact: true }).click()
  await page.getByRole('textbox', { name: 'Name of the new team' }).fill(team)
  await page.getByRole('button', { name: 'Create the team' }).click()
  await page.getByRole('link', { name: team, exact: true }).click()
  await expect(page.getByText('As for the company.')).toBeVisible()

  const hosts = page.getByRole('textbox', { name: 'Hosts, with commas between them' })
  await hosts.fill('mirror.example.com, pypi.org')
  await page.getByRole('button', { name: 'Save the hosts' }).click()
  await expect(page.getByText('Now: mirror.example.com, pypi.org')).toBeVisible()
  await page.getByRole('button', { name: 'Reset the list' }).click()
  await expect(page.getByText('As for the company.')).toBeVisible()
})
