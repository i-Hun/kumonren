import { expect, signIn, test } from './fixtures'
import { skillPackage } from './skillPackage'

const name = `e2e-import-${Date.now().toString(36)}`
// A branch instead of a commit: the hub refuses it before it asks the host.
test.use({ refusals: ['401 /api/v1/me', '422 /api/v1/skill-imports'] })

test('a person imports a skill from an archive and opens its draft', async ({ page }) => {
  await page.goto('/app/')
  await signIn(page)
  await page.getByRole('link', { name: 'Skills', exact: true }).click()
  const main = page.getByRole('main')
  await main.getByRole('link', { name: 'Import skills' }).click()
  await expect(page.getByRole('heading', { level: 1, name: 'Import skills' })).toBeVisible()

  await main
    .getByRole('textbox', { name: 'Address of the repository' })
    .fill('https://github.com/octo/kit')
  await main.getByRole('textbox', { name: 'Commit' }).fill('main')
  await main.getByRole('button', { name: 'Import', exact: true }).click()
  await expect(main.getByRole('alert')).toContainText('Give the full commit')

  await main.getByRole('radio', { name: 'An archive from this computer' }).click()
  await main.getByLabel('Archive', { exact: true }).setInputFiles(skillPackage(name))
  await main.getByRole('button', { name: 'Import', exact: true }).click()
  await expect(main.getByRole('heading', { name: 'Imported now' })).toBeVisible()
  await expect(main.getByRole('status')).toHaveText('1 draft, 2 left out.')
  await expect(main.getByText(`skills/${name}/scripts/run.sh: a script`)).toBeVisible()
  // An earlier import of the same scope may name the same server.
  await expect(
    main.getByRole('list', { name: 'MCP servers' }).getByText('docs: https://mcp.example.com/mcp'),
  ).toBeVisible()

  // A repeat overwrites nothing, and the first import is in the list.
  await main.getByRole('button', { name: 'Import', exact: true }).click()
  await expect(main.getByRole('status')).toHaveText('0 drafts, 3 left out.')
  const first = main
    .getByRole('list', { name: 'Earlier imports' })
    .getByRole('listitem')
    .filter({ hasText: 'An uploaded archive' })
    .filter({ has: page.getByRole('link', { name, includeHidden: true }) })
  await first.getByText('An uploaded archive').click()
  await first.getByRole('link', { name }).click()
  await expect(page.getByRole('heading', { level: 1, name: `${name}, version 1` })).toBeVisible()
  await expect(page.getByRole('button', { name: 'Send to review' })).toBeVisible()
  await page.waitForLoadState('networkidle')
})
