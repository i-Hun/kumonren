import { expect, signIn, test, write } from './fixtures'

const name = `e2e-agent-${Date.now().toString(36)}`
const started = `e2e-start-${Date.now().toString(36)}`
// The agent is not there before its first draft, and not in use before the end.
test.use({
  refusals: [
    '401 /api/v1/me',
    `404 /api/v1/skills/${name}`,
    `404 /api/v1/skills/${name}/history`,
    `404 /api/v1/skills/${started}/history`,
  ],
})

const agent = (description: string, tools: string) =>
  `---\nname: ${name}\ndescription: ${description}\ntools: [${tools}]\nskills: []\n---\nAnswer briefly.\n`

test('a person writes an agent, puts it in use, takes it back and talks to it', async ({
  page,
}) => {
  test.slow()
  await page.goto('/app/')
  await signIn(page)
  await page.getByRole('link', { name: 'Agents', exact: true }).click()
  await page.getByRole('textbox', { name: 'Name of the new agent' }).fill(name)
  await page.getByRole('button', { name: 'Write it' }).click()

  // The list of tools writes into the file.
  const text = page.getByRole('textbox', { name: 'Text of AGENT.md' })
  await page.getByRole('button', { name: 'Add send', exact: true }).click()
  await expect(text).toHaveValue(/\ntools: \[send\]\n/)

  // What the check finds stands beside the text.
  await text.fill(agent('First version.', 'send, nothing'))
  await page.getByRole('button', { name: 'Save draft' }).click()
  await expect(page.getByRole('status')).toHaveText('Saved.')
  await expect(page.getByText('AGENT.md: tool unknown nothing')).toBeVisible()
  await text.fill(agent('First version.', 'send'))
  const delegation = page.getByRole('combobox', { name: 'Delegation' })
  await expect(delegation).toHaveText('Auto')
  await delegation.click()
  await page.getByRole('option', { name: 'Orchestrator', exact: true }).click()
  const draft = agent('First version.', 'send').replace(
    'skills: []',
    'skills: []\ndelegation: orchestrator',
  )
  await expect(text).toHaveValue(draft)
  await page.getByRole('button', { name: 'Save draft' }).click()
  await expect(page.getByText('tool unknown')).toBeHidden()
  await expect(page.getByRole('button', { name: 'Send to review' })).toBeEnabled()
  await page.reload()
  await expect(text).toHaveValue(draft)
  await expect(delegation).toHaveText('Orchestrator')
  await page.getByRole('button', { name: 'Send to review' }).click()
  await page.getByRole('button', { name: 'Publish' }).click()
  await expect(page.getByRole('status')).toHaveText('Published.')
  await page.getByRole('link', { name: 'Back to the agent' }).click()
  await page.getByRole('button', { name: 'Put in use' }).click()
  await expect(page.getByRole('heading', { name: 'In use: version 1' })).toBeVisible()

  await page.getByRole('link', { name: 'Write version 2' }).click()
  await text.fill(agent('Second version.', 'send'))
  await page.getByRole('button', { name: 'Save draft' }).click()
  await page.getByRole('button', { name: 'Send to review' }).click()
  await page.getByRole('button', { name: 'Publish' }).click()
  await expect(page.getByRole('status')).toHaveText('Published.')
  await page.getByRole('link', { name: 'Back to the agent' }).click()
  await page.getByRole('button', { name: 'Put in use' }).click()
  await expect(page.getByRole('heading', { name: 'In use: version 2' })).toBeVisible()
  // Roll back.
  await page.getByRole('button', { name: 'Put in use' }).click()
  await expect(page.getByRole('heading', { name: 'In use: version 1' })).toBeVisible()

  await page.getByRole('link', { name: 'Agents', exact: true }).click()
  await expect(page.getByRole('link', { name, exact: true }).first()).toBeVisible()

  await page.getByRole('link', { name: 'New conversation' }).click()
  await page.getByRole('combobox', { name: 'Written agent' }).click()
  await page.getByRole('option', { name, exact: true }).click()
  await write(page, 'Hello, agent')
  await expect(page).toHaveURL(/\/app\/c\/[0-9a-f]{32}$/)
  await expect(page.getByText('You wrote: Hello, agent')).toBeVisible()
  await expect(page.getByRole('main').getByText(name, { exact: true }).first()).toBeVisible()
  await page.waitForLoadState('networkidle')
})

test('a person makes a draft from a template', async ({ page }) => {
  await page.goto('/app/')
  await signIn(page)
  await page.getByRole('link', { name: 'Agents', exact: true }).click()
  await page.getByRole('combobox', { name: 'Start from' }).click()
  await page.getByRole('option', { name: 'coder', exact: true }).click()
  await page.getByRole('textbox', { name: 'Name of the new agent' }).fill(started)
  await page.getByRole('button', { name: 'Write it' }).click()

  const text = page.getByRole('textbox', { name: 'Text of AGENT.md' })
  await expect(text).toHaveValue(new RegExp(`^---\nname: ${started}\n`))
  await page.getByRole('button', { name: 'Save draft' }).click()
  await expect(page.getByRole('status')).toHaveText('Saved.')
  // The check finds nothing, and the draft waits for the usual review.
  await expect(page.getByRole('button', { name: 'Send to review' })).toBeEnabled()
})
