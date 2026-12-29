import { createTeam, expect, signIn, test } from './fixtures'

// The local user is the administrator of the stand, and the stand-in is an MCP
// server that lists its tools to whoever has its key.
test('an administrator adds a server, chooses its tools and teams and keeps its key', async ({
  page,
}) => {
  const stamp = Date.now().toString(36)
  const team = `e2e-mcp-${stamp}`
  const name = `crm-${stamp}`
  await page.goto('/app/')
  await signIn(page)
  await createTeam(page, team)

  await page.getByRole('link', { name: 'Tool servers' }).click()
  const main = page.getByRole('main')
  await main.getByRole('textbox', { name: 'Name' }).fill(name)
  await main
    .getByRole('textbox', { name: 'Address', exact: true })
    .fill('http://e2e-provider:8080/mcp')
  await main.getByRole('textbox', { name: 'Key', exact: true }).fill('Bearer e2e-key')
  await main.getByRole('button', { name: 'Read its tools' }).click()

  await expect(main.getByRole('combobox', { name: 'Question before drop_customer' })).toHaveText(
    'Ask, cannot be undone',
  )
  await main.getByRole('checkbox', { name: 'drop_customer' }).click()
  await main.getByRole('radio', { name: 'Only these teams' }).click()
  await main.getByRole('checkbox', { name: team, exact: true }).click()
  await main.getByRole('button', { name: 'Add the server' }).click()

  const row = main.getByRole('list', { name: 'Servers' }).getByRole('listitem').filter({
    hasText: name,
  })
  await expect(row).toContainText(`1 tool. Teams: ${team}. A key is kept, sent in authorization.`)
  expect(await (await page.request.get('/api/v1/mcp-servers')).text()).not.toContain('e2e-key')
  await page.reload()
  await expect(row).toContainText('1 tool.')

  await row.getByRole('button', { name: `Switch off ${name}` }).click()
  await expect(row).toContainText('Off')
})
