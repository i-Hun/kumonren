import { expect, joinNewTeam, signIn, test } from './fixtures'

test('scheduling a task requires budget confirmation and can be cancelled', async ({ page }) => {
  const team = `later-${Date.now().toString(36)}`
  await page.goto('/app/')
  await signIn(page)
  await joinNewTeam(page, team)
  await page.goto(`/app/teams/${team}/board?view=table`)
  await page.getByRole('textbox', { name: 'Title' }).fill('Review totals')
  await page.getByRole('radio', { name: 'The agent' }).click()
  await page.getByRole('combobox', { name: 'Card model' }).click()
  const choice = page.getByRole('option').nth(1)
  const model = await choice.innerText()
  await choice.click()
  await page.getByRole('button', { name: 'Add task', exact: true }).click()
  await page.getByRole('link', { name: 'Review totals' }).click()

  const actions: unknown[] = []
  page.on('request', (request) => {
    if (request.url().endsWith('/actions')) actions.push(request.postDataJSON())
  })
  const tomorrow = new Date(Date.now() + 86_400_000).toISOString().slice(0, 10)
  const details = page.getByRole('region', { name: 'Task details', exact: true })
  await details.getByLabel('Start at', { exact: true }).fill(`${tomorrow}T12:00`)
  const schedule = details.getByRole('button', { name: 'Schedule', exact: true })
  await schedule.click()
  await expect(page.getByText(/uses your budget/)).toBeVisible()
  await page.getByRole('button', { name: 'Cancel', exact: true }).click()
  await expect(schedule).toBeVisible()
  expect(actions).toEqual([])
  await schedule.click()
  await page.getByRole('button', { name: 'Schedule agent' }).click()
  const startsAt = details.getByText(/Starts at/)
  await expect(startsAt).toBeVisible()
  expect(actions).toEqual([expect.objectContaining({ action: 'schedule', model })])
  await details.getByRole('button', { name: 'Unschedule', exact: true }).click()
  await expect(startsAt).toBeHidden()
})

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
