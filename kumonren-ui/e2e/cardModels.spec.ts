import { expect, test } from '@playwright/test'
import { card, models, personalDetail, select, shot } from './cardModelFixtures'

const board = '/api/v1/teams/ops/board'
// Keep the operator's choices and the state of in-flight attempts under test control.
test.beforeEach(async ({ page }) => {
  const session = { person: { id: 'p1', name: 'Ann' }, form_key: 'key-1', administrator: false }
  await page.route('**/board/*/files', (route) => route.fulfill({ json: { files: [] } }))
  await page.route('**/api/v1/me', (route) => route.fulfill({ json: session }))
  await page.route('**/api/v1/agents', (route) =>
    route.fulfill({ json: { teams: ['ops'], models, agents: [] } }),
  )
  await page.route('**/api/v1/team-profiles', (route) =>
    route.fulfill({
      json: { teams: [{ slug: 'ops', name: 'ops', mark: 'users', may_edit: false }] },
    }),
  )
  await page.route('**/api/v1/spend', (route) => route.fulfill({ json: { warnings: [] } }))
  await page.route('**/api/v1/sessions*', (route) =>
    route.fulfill({ json: { sessions: [], active: [], next_cursor: null } }),
  )
  await page.route('**/api/v1/wiki/settings', (route) =>
    route.fulfill({ json: { installation: { enabled: false } } }),
  )
})

test('a lead sets one board model without changing a card chosen separately', async ({ page }) => {
  let model: string | null = null
  await page.route(`**${board}/model`, (route) => {
    if (route.request().method() === 'GET')
      return route.fulfill({ json: { models, model, can_edit: true } })
    expect(route.request().headers()['idempotency-key']).toBeTruthy()
    expect(route.request().headers()['x-form-key']).toBe('key-1')
    model = route.request().postDataJSON().model
    return route.fulfill({ json: { replayed: false } })
  })
  await page.route(`**${board}`, (route) => {
    const tasks = [
      { ...card, model: model ?? 'Atlas', model_source: model ? 'setting' : 'chat' },
      { ...card, id: 't2', title: 'Forecast', model: 'Atlas', model_source: 'card' },
    ]
    return route.fulfill({ json: { tasks } })
  })
  await page.goto('/app/teams/ops/board')
  await page.getByRole('heading', { name: 'Board of ops' }).waitFor()
  await expect(page.getByRole('link', { name: card.title })).toBeVisible()
  await expect(page.getByText('Atlas · from chat')).toBeVisible()
  await page.getByRole('button', { name: 'Board model' }).click()
  await select(page, 'Model for this board', 'Swift')
  await shot(page, 'team-model-setting')
  await page.getByRole('button', { name: 'Save setting' }).click()
  await expect(page.getByText('Swift · from setting')).toBeVisible()
  await expect(page.getByText('Atlas · chosen for card')).toBeVisible()
  await shot(page, 'team-board-models')
  await page.getByRole('button', { name: 'Board model' }).click()
  await select(page, 'Model for this board', 'No board setting')
  await page.getByRole('button', { name: 'Save setting' }).click()
  await page.getByRole('button', { name: 'Table', exact: true }).click()
  await expect(page.getByRole('row').filter({ hasText: card.title })).toContainText(
    'Atlas · from chat',
  )
})

test('Graph shows distinct sources for the same model', async ({ page }) => {
  const tasks = [
    { ...card, model: 'Atlas', model_source: 'setting' },
    { ...card, id: 't2', title: 'Forecast', model: 'Atlas', model_source: 'card' },
  ]
  await page.route(`**${board}/model`, (route) =>
    route.fulfill({ json: { models, model: 'Atlas', can_edit: false } }),
  )
  await page.route(`**${board}`, (route) => route.fulfill({ json: { tasks } }))
  await page.goto('/app/teams/ops/board?view=table')
  await expect(page.getByRole('row', { name: /Check the totals/ })).toContainText('from setting')
  await page.getByRole('button', { name: 'Graph', exact: true }).click()
  const check = async (name: string, label: string) => {
    const model = page.getByRole('article', { name }).getByTitle(label, { exact: true })
    await expect(model).toBeVisible()
    await expect(model).toHaveText(label)
  }
  await check(card.title, 'Atlas · from setting')
  await check('Forecast', 'Atlas · chosen for card')
  await shot(page, 'graph-model-sources')
})

test('a member can replace an unavailable model for a retry, not for the team', async ({
  page,
}) => {
  let model = 'Retired'
  let running = false
  const task = () => ({
    ...card,
    model,
    model_source: 'card',
    revision: running ? 3 : 2,
    status: running ? 'running' : 'ready',
  })
  await page.route(`**${board}/model`, (route) =>
    route.fulfill({ json: { model: 'Atlas', models, can_edit: false } }),
  )
  await page.route(`**${board}`, (route) => route.fulfill({ json: { tasks: [task()] } }))
  await page.route(`**${board}/t1`, (route) => {
    const attempts = [
      { revision: 1, model: 'Atlas', cost_micro: null },
      { revision: 2, model: 'Retired', cost_micro: 1500 },
      ...(running ? [{ revision: 3, model, cost_micro: 0 }] : []),
    ].map((attempt) => ({ ...attempt, who: 'agent', answer: null, result: null, note: null }))
    const plan = { mode: 'classic', start_at: null, start_note: null }
    return route.fulfill({
      json: { task: task(), attempts, comments: [], can_edit: false, plan, cycles: [], run: null },
    })
  })
  await page.route(`**${board}/t1/model`, (route) => {
    expect(route.request().postDataJSON()).toEqual({ model: 'Swift', revision: 2 })
    model = route.request().postDataJSON().model
    return route.fulfill({ json: { replayed: false } })
  })
  await page.route(`**${board}/t1/actions`, (route) => {
    expect(route.request().postDataJSON()).toEqual({
      action: 'start',
      assignment: 1,
      revision: 2,
      model: 'Swift',
    })
    running = true
    return route.fulfill({ json: { replayed: false } })
  })
  await page.goto('/app/teams/ops/board')
  await page.getByRole('heading', { name: 'Board of ops' }).waitFor()
  await page.getByRole('button', { name: 'Board model' }).click()
  await expect(page.getByText(/Only the team lead/)).toBeVisible()
  await expect(page.getByRole('button', { name: 'Save setting' })).toHaveCount(0)
  await page.keyboard.press('Escape')
  await expect(page.getByRole('listitem').filter({ hasText: card.title })).toContainText(
    'Model unavailable',
  )
  await page.getByRole('link', { name: card.title }).click()
  const panel = page.getByRole('dialog')
  await expect(panel.getByText('Retired · chosen for card')).toBeVisible()
  await expect(panel.getByText(/no longer available/)).toBeVisible()
  await expect(panel.getByRole('button', { name: 'Start', exact: true })).toBeDisabled()
  await shot(page, 'unavailable-card-model')
  await page.getByRole('combobox', { name: 'Card model' }).click()
  await expect(page.getByRole('option', { name: 'Retired' })).toHaveCount(0)
  await page.getByRole('option', { name: 'Swift' }).click()
  await panel.getByRole('button', { name: 'Save model' }).click()
  await expect(panel.getByText('Swift · chosen for card')).toBeVisible()
  await panel.getByRole('button', { name: 'Start', exact: true }).click()
  await panel.getByRole('button', { name: 'Start agent' }).click()
  await expect(panel.getByRole('article').first()).toContainText('Atlas · Cost unavailable')
  await expect(panel).toContainText('the lead and its executors share one bill')
  await expect(panel.getByRole('article').nth(1)).toContainText('Retired · $0.0015')
  await expect(panel.getByRole('article').last()).toContainText('Swift · $0.00')
  await expect(panel.getByRole('combobox', { name: 'Card model' })).toHaveCount(0)
  await panel.getByRole('article').last().scrollIntoViewIfNeeded()
  await shot(page, 'attempt-model-cost')
})

test('a stale move cannot start an agent when the board model was cleared', async ({ page }) => {
  let model: string | null = 'Atlas'
  await page.route(`**${board}/model`, (route) =>
    route.fulfill({ json: { model, models, can_edit: false } }),
  )
  await page.route(`**${board}`, (route) =>
    route.fulfill({ json: { tasks: [{ ...card, model, model_source: model && 'setting' }] } }),
  )
  const actions: unknown[] = []
  await page.route(`**${board}/t1/actions`, (route) => {
    actions.push(route.request().postDataJSON())
    return route.fulfill({ status: 409, json: { error: 'model_not_selected' } })
  })
  await page.goto('/app/teams/ops/board')
  async function move() {
    await page.getByRole('button', { name: `Move ${card.title}` }).click()
    await page.getByRole('menuitem', { name: /Start/ }).click()
  }
  const dialog = page.getByRole('dialog')
  await move()
  await expect(dialog).toContainText('Atlas · from setting')
  model = null
  await expect(page.locator('[data-id="t1"]')).toContainText('No model selected')
  await expect(dialog).toContainText('Atlas · from setting')
  const start = dialog.getByRole('button', { name: 'Start agent' })
  await start.click()
  await expect(dialog).toBeHidden()
  await expect(page.getByRole('alert')).toContainText('Choose a model before the agent can start.')
  await move()
  await expect(dialog).toContainText('No model selected')
  await expect(start).toBeDisabled()
  expect(actions).toEqual([{ action: 'start', model: 'Atlas', revision: 0, assignment: 1 }])
})

test('a schedule from the table needs fresh confirmation after a concurrent model edit', async ({
  page,
}) => {
  let model = 'Atlas'
  let startAt: number | null = null
  const task = () => ({ ...card, model, model_source: 'card' })
  await page.route(`**${board}/model`, (route) =>
    route.fulfill({ json: { model: null, models, can_edit: false } }),
  )
  await page.route(`**${board}`, (route) => route.fulfill({ json: { tasks: [task()] } }))
  await page.route(`**${board}/t1`, (route) =>
    route.fulfill({
      json: {
        task: task(),
        plan: { mode: 'classic', start_at: startAt, start_note: null },
        attempts: [],
        comments: [],
        can_edit: false,
        cycles: [],
        run: null,
      },
    }),
  )
  const sent: unknown[] = []
  await page.route(`**${board}/t1/actions`, (route) => {
    const body = route.request().postDataJSON()
    sent.push(body)
    // Another member saves a new model just before the hub takes the lock.
    model = 'Swift'
    if (body.model !== model)
      return route.fulfill({ status: 409, json: { error: 'task_model_changed' } })
    startAt = body.start_at
    return route.fulfill({ json: { replayed: false } })
  })
  await page.goto('/app/teams/ops/board?view=table')
  await page.getByRole('link', { name: card.title }).click()
  const local = '2028-01-02T10:30'
  await page.getByLabel('Start at').fill(local)
  const ask = page.getByRole('button', { name: 'Schedule', exact: true })
  const confirm = page.getByRole('button', { name: 'Schedule agent' })
  await ask.click()
  await confirm.click()
  await expect(page.getByRole('alert')).toContainText('The card model changed')
  await expect(confirm).toBeHidden()
  await expect(page.getByText('Swift · chosen for card')).toBeVisible()
  const start_at = await page.evaluate((date) => new Date(date).getTime() / 1000, local)
  const request = { action: 'schedule', revision: 0, start_at }
  expect(sent).toEqual([{ ...request, model: 'Atlas' }])
  await ask.click()
  await expect(page.getByText('Swift · chosen for card')).toHaveCount(2)
  await confirm.click()
  await expect(page.getByText(/Starts at/)).toBeVisible()
  expect(sent[1]).toEqual({ ...request, model: 'Swift' })
})

test('the personal board keeps its setting separate and accepts an explicit choice', async ({
  page,
}) => {
  const path = '/api/v1/board'
  let model: string | null = null
  let created: { title: string; model: string | null } | undefined
  await page.route(`**${path}/model`, (route) => {
    if (route.request().method() === 'GET')
      return route.fulfill({ json: { models, model, can_edit: true } })
    model = route.request().postDataJSON().model
    return route.fulfill({ json: { replayed: false } })
  })
  await page.route(`**${path}`, (route) => {
    const saved = { ...card, id: 'new', model_source: 'card', lease_expired: false }
    if (route.request().method() === 'POST') {
      created = route.request().postDataJSON()
      return route.fulfill({ json: { task: { ...saved, ...created }, replayed: false } })
    }
    const original = {
      ...card,
      revision: 1,
      model,
      model_source: model && 'setting',
      lease_expired: false,
    }
    return route.fulfill({
      json: { tasks: [original, ...(created ? [{ ...saved, ...created }] : [])] },
    })
  })
  await page.route(`**${path}/t1`, (route) =>
    route.fulfill({
      json: personalDetail(
        { ...card, revision: 1, model, model_source: model && 'setting', lease_expired: false },
        { revision: 1, model: 'Atlas', cost_micro: null },
      ),
    }),
  )
  await page.goto('/app/board')
  await page.getByRole('heading', { name: 'My board' }).waitFor()
  await page.getByRole('button', { name: 'Board model' }).click()
  await select(page, 'Model for this board', 'Swift')
  await page.getByRole('button', { name: 'Save setting' }).click()
  await expect(page.getByText('Swift · from setting')).toBeVisible()
  const lane = page.getByRole('region', { name: 'To do', exact: true })
  await lane.getByRole('button', { name: 'Add to To do', exact: true }).click()
  await page.getByRole('textbox', { name: 'Title' }).fill('Prepare charts')
  await select(page, 'Card model', 'Atlas')
  await page.getByRole('button', { name: 'Add task' }).click()
  await expect(page.getByText('Atlas · chosen for card')).toBeVisible()
  await shot(page, 'personal-board')
  await page.getByRole('link', { name: card.title }).click()
  await expect(page.getByRole('dialog')).toContainText('Atlas · Cost unavailable')
  await expect(page.getByRole('dialog')).toContainText('one conversation can cover several cards')
})

test('an expired personal attempt can change model without losing its history', async ({
  page,
}) => {
  const path = '/api/v1/board'
  const attempt = { revision: 3, model: 'Retired', cost_micro: null }
  let expired = false
  let ready = false
  await page.route(`**${path}/model`, (route) =>
    route.fulfill({ json: { model: null, models, can_edit: true } }),
  )
  const task = () => ({
    ...card,
    revision: 3,
    model: ready ? 'Swift' : 'Retired',
    model_source: 'card',
    status: ready ? 'ready' : 'running',
    lease_expired: !ready && expired,
  })
  await page.route(`**${path}`, (route) => route.fulfill({ json: { tasks: [task()] } }))
  await page.route(`**${path}/t1`, (route) =>
    route.fulfill({ json: personalDetail(task(), attempt) }),
  )
  await page.route(`**${path}/t1/model`, (route) => {
    expect(route.request().postDataJSON()).toEqual({ model: 'Swift', revision: 3 })
    ready = true
    return route.fulfill({ json: { replayed: false } })
  })
  await page.goto('/app/board')
  await page.getByRole('link', { name: card.title }).click()
  const panel = page.getByRole('dialog')
  await expect(panel.getByRole('article')).toContainText('Retired')
  const choice = panel.getByRole('combobox', { name: 'Card model' })
  await expect(choice).toHaveCount(0)
  expired = true
  await expect(panel).toContainText('lease expired')
  await choice.click()
  await page.getByRole('option', { name: 'Swift' }).click()
  await panel.getByRole('button', { name: 'Save model' }).click()
  await expect(panel).toContainText('Swift · chosen for card')
  await expect(panel.getByRole('article')).toContainText('Retired · Cost unavailable')
  await expect(panel).not.toContainText('lease expired')
})

test('a team plan sends one model for several agent cards and retries the same request', async ({
  page,
}) => {
  await page.route(`**${board}/model`, (route) =>
    route.fulfill({ json: { model: null, models, can_edit: false } }),
  )
  const keys: string[] = []
  const titles = ['Check the totals', 'Prepare charts']
  const tasks = titles.map((title, i) => ({
    ...card,
    title,
    id: `t${i}`,
    model: 'Swift',
    model_source: 'card',
  }))
  await page.route(`**${board}`, (route) =>
    route.fulfill({ json: { tasks: keys.length === 2 ? tasks : [] } }),
  )
  await page.route(`**${board}/plan`, (route) => {
    const request = route.request()
    expect(request.postDataJSON()).toEqual({
      model: 'Swift',
      cards: titles.map((title) => ({ title, assignee: 'agent' })),
    })
    keys.push(request.headers()['idempotency-key']!)
    if (keys.length === 1) return route.fulfill({ status: 503, json: { error: 'try_again' } })
    return route.fulfill({ json: { tasks, replayed: true } })
  })
  await page.goto('/app/teams/ops/board')
  await page.getByRole('button', { name: 'Add plan' }).click()
  await page.getByRole('textbox', { name: 'Task titles' }).fill(titles.join('\n'))
  await select(page, 'Plan model', 'Swift')
  await shot(page, 'plan-model')
  await page.getByRole('button', { name: 'Create plan' }).click()
  await expect(page.getByRole('alert')).toContainText('Try again')
  await page.getByRole('button', { name: 'Create plan' }).click()
  await expect(page.getByText('Swift · chosen for card')).toHaveCount(2)
  expect(keys[0]).toBeTruthy()
  expect(keys[1]).toBe(keys[0])
})
