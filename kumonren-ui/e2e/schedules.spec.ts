import { expect, signIn, test } from './fixtures'

// The stand has a secret for events, so a program can start the agent.
test('an event of a program starts the agent, and the schedule is taken away', async ({ page }) => {
  const name = `e2e-alarm-${Date.now().toString(36)}`
  const prompt = `${name}: say hello`
  await page.goto('/app/')
  await signIn(page)
  await page.getByRole('link', { name: 'Schedules and events' }).click()

  await page.getByRole('textbox', { name: 'Name', exact: true }).fill(name)
  await page.getByRole('textbox', { name: 'What the agent should do' }).fill(prompt)
  await page.getByRole('radio', { name: 'On an event of a program' }).click()
  await page.getByRole('combobox', { name: 'Check of the events' }).click()
  await page.getByRole('option', { name: 'The secret itself in a header' }).click()
  await page.getByRole('textbox', { name: 'Header' }).fill('x-token')
  await page.getByRole('button', { name: 'Create' }).click()

  const address = await page.getByRole('textbox', { name: 'Address for the events' }).inputValue()
  const secret = await page.getByRole('textbox', { name: 'Secret for the events' }).inputValue()
  // As the program: without the session of the person.
  const taken = await fetch(address, {
    method: 'POST',
    headers: { 'x-token': secret },
    body: 'The disk is full',
  })
  expect(taken.status).toBeLessThan(300)

  // The hub sends it within seconds, and the page asks until then.
  await page.getByRole('button', { name: `Starts of ${name}` }).click()
  const starts = page.getByRole('list', { name: `Past starts of ${name}` })
  await starts.getByRole('link', { name: 'Sent: open the conversation' }).click()
  await expect(page).toHaveURL(/\/app\/c\/trigger-/)
  await expect(page.getByRole('main').getByText(prompt).first()).toBeVisible()

  await page.getByRole('link', { name: 'Schedules and events' }).click()
  await page.getByRole('button', { name: `Pause ${name}` }).click()
  await expect(page.getByRole('button', { name: `Resume ${name}` })).toBeVisible()
  await page.getByRole('button', { name: `Resume ${name}` }).click()
  await expect(page.getByRole('button', { name: `Pause ${name}` })).toBeVisible()

  await page.getByRole('button', { name: `Remove ${name}` }).click()
  await page.getByRole('button', { name: 'Remove for good' }).click()
  await expect(page.getByRole('button', { name: `Remove ${name}` })).toHaveCount(0)
})
