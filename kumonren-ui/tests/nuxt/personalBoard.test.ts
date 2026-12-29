import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import { RouterView } from 'vue-router'
import CardModelSelect from '~/components/CardModelSelect.vue'
import TaskActions from '~/components/TaskActions.vue'
import TaskContent from '~/components/TaskContent.vue'
import TaskThread from '~/components/TaskThread.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json } from '../hubStandIn'

const board = '/api/v1/board'
const card = {
  id: 't1',
  title: 'Write the report',
  body: 'By Friday.',
  status: 'ready',
  assignee: 'agent',
  assignment: 3,
  revision: 0,
  model: 'Swift',
  model_source: 'card',
  waits_for: [],
  block: null,
  review_required: true,
  comment_count: 0,
  lease_expired: false,
}
const idea = { ...card, id: 'idea', title: 'Try a chart', assignee: 'draft' }
const plan = { ...card, id: 'plan', title: 'List regions', assignee: null }
const mine = { ...card, id: 'mine', title: 'Check totals', assignee: 'p1' }
let page: VueWrapper

afterEach(() => {
  page?.unmount()
  vi.unstubAllGlobals()
})

async function open(route: string, routes: Parameters<typeof hubStandIn>[0] = {}) {
  const hub = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1' })],
    [`GET ${board}/model`]: [json({ model: null, models: ['Swift'], can_edit: true })],
    [`GET ${board}`]: [json({ tasks: [idea, plan, mine, card] })],
    ...routes,
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  page = await mountSuspended(RouterView, { route })
  await flushPromises()
  return hub
}

it('separates ideas from chat plans and follows a running card on my board', async () => {
  const waiting = { ...idea, id: 'wait', title: 'Check data', status: 'todo', waits_for: ['mine'] }
  const hub = await open('/board', {
    [`GET ${board}`]: [
      json({ tasks: [idea, waiting, plan, mine, card] }),
      json({ tasks: [idea, plan, mine, { ...card, status: 'running', asks: 'question' }] }),
    ],
  })
  const titles = (lane: string) => page.findAll(`[data-column="${lane}"] a`).map((a) => a.text())
  expect(titles('draft')).toEqual([idea.title, waiting.title])
  expect(titles('todo')).toEqual([plan.title, mine.title, card.title])
  expect(page.get('[data-id="plan"]').text()).toContain('Chat plan')
  expect(page.get('[data-id="mine"]').text()).toContain('me')
  expect(page.get('[data-id="t1"]').text()).toContain('the agent')
  expect(page.text()).not.toContain('Add plan')
  document.dispatchEvent(new Event('visibilitychange'))
  await vi.waitFor(() => expect(titles('running')).toEqual([card.title]))
  expect(page.get('[data-id="t1"]').text()).toContain('Has a question')
  expect(hub.to('GET', board).at(-1)?.headers.get('x-unattended')).toBe('1')
})

it('pins the displayed model and prerequisites before handing work to the agent', async () => {
  const hub = await open('/board?view=table', {
    [`POST ${board}`]: [json({ task: card, replayed: false })],
  })
  await page.get('[aria-label="Title"]').setValue('Check dates')
  await page.get('[role="radio"][value="agent"]').trigger('click')
  expect(page.get('button[type="submit"]').attributes('disabled')).toBeDefined()
  expect(page.text()).toContain('Choose a model before the agent can start.')
  expect(page.text()).not.toContain('Require evidence')
  expect(page.text()).not.toContain('Goal')
  page.getComponent(CardModelSelect).vm.$emit('update:modelValue', 'Swift')
  const label = page.findAll('label').find((item) => item.text() === mine.title)!
  await page.get(`#${CSS.escape(label.attributes('for')!)}`).trigger('click')
  await page.get('form').trigger('submit')
  await flushPromises()
  expect(hub.to('POST', board).map((request) => request.body)).toEqual([
    { title: 'Check dates', body: '', model: 'Swift', assignee: 'agent', waits_for: ['mine'] },
  ])
})

it.each([
  ['me', 'p1'],
  ['draft', 'draft'],
])('creates a %s card without needing a model or starting it', async (radio, assignee) => {
  const hub = await open('/board?view=table', {
    [`POST ${board}`]: [json({ task: mine, replayed: false })],
  })
  await page.get('[aria-label="Title"]').setValue('Read the data')
  await page.get(`[role="radio"][value="${radio}"]`).trigger('click')
  await page.get('form').trigger('submit')
  await flushPromises()
  expect(hub.to('POST', board).map((request) => request.body)).toEqual([
    { title: 'Read the data', body: '', assignee, waits_for: [] },
  ])
})

it.each([
  ['/board', board, 'Remove the team review directive from the first line of this personal task.'],
  ['/teams/ops/board', '/api/v1/teams/ops/board', 'The hub refused the team review policy.'],
])('explains a refused review directive on %s', async (route, api, advice) => {
  await open(`${route}?view=table`, {
    [`GET ${api}/model`]: [json({ model: null, models: ['Swift'], can_edit: true })],
    [`GET ${api}`]: [json({ tasks: [] })],
    [`POST ${api}`]: [json({ error: 'invalid_agent_review' }, 422)],
  })
  await vi.waitFor(() => expect(page.find('[aria-label="Title"]').exists()).toBe(true))
  await page.get('[aria-label="Title"]').setValue('Read the data')
  await page.get('form').trigger('submit')
  await flushPromises()
  expect(page.text()).toContain(advice)
  expect(page.text().includes('personal task')).toBe(api === board)
})

function detail(task: object, extra: object = {}) {
  return json({
    task,
    can_edit: true,
    attempts: [],
    run: null,
    comments: [],
    plan: { mode: 'classic', start_at: null, start_note: null },
    cycles: [],
    ...extra,
  })
}

it('keeps a legacy team marker editable as ordinary personal plan text', async () => {
  const body = '[evidence-required]\nCheck totals'
  await open('/board/plan', { [`GET ${board}/plan`]: [detail({ ...plan, body })] })
  expect(page.text()).not.toContain('Evidence required')
  expect(page.getComponent(TaskActions).text()).toContain('Assign')
  await page
    .findAll('button')
    .find((button) => button.text() === 'Edit task')!
    .trigger('click')
  expect(page.get<HTMLTextAreaElement>('[aria-label="Body"]').element.value).toBe(body)
})

it('hands a draft to the agent using its saved model and never offers manual dispatch', async () => {
  const path = `${board}/idea`
  const hub = await open('/board', {
    [`GET ${path}`]: [
      detail({ ...idea, model: null, model_source: null }),
      detail(idea),
      detail({ ...idea, assignee: 'agent', assignment: 4 }),
    ],
    [`POST ${path}/model`]: [json({ replayed: false })],
    [`POST ${path}/actions`]: [json({ replayed: false })],
  })
  await page.get('[data-id="idea"] a').trigger('click')
  await vi.waitFor(() => expect(page.findComponent(TaskActions).exists()).toBe(true))
  const actions = page.getComponent(TaskActions)
  const assign = actions.findAll('form').find((form) => form.text().includes('Assign'))!
  await assign.get('[role="radio"][value="agent"]').trigger('click')
  expect(assign.get('button[type="submit"]').attributes('disabled')).toBeDefined()
  const body = page.getComponent(TaskContent)
  body.getComponent(CardModelSelect).vm.$emit('update:modelValue', 'Swift')
  await flushPromises()
  expect(assign.get('button[type="submit"]').attributes('disabled')).toBeDefined()
  await body
    .findAll('form')
    .find((form) => form.text().includes('Save model'))!
    .trigger('submit')
  await flushPromises()
  await assign.trigger('submit')
  await flushPromises()
  expect(hub.to('POST', `${path}/actions`).map((request) => request.body)).toEqual([
    { action: 'assign', assignee: 'agent', assignment: 3, model: 'Swift' },
  ])
  expect(body.text()).not.toContain('Change plan')
  expect(actions.findAll('button').map((button) => button.text())).not.toContain('Start')
})

it('answers in the private thread and reviews the resulting files on the card', async () => {
  const path = `${board}/t1`
  const question = {
    id: 'q1',
    author: 'agent',
    kind: 'question',
    text: 'Which region?',
    created_at: '2026-12-25T18:41:23Z',
    can_answer: true,
  }
  const waiting = { ...card, status: 'running', revision: 1, asks: 'question' }
  const file = { id: 'f1', name: 'chart.csv', bytes: 1024, turn_id: 'r1', conversation: 'work/1' }
  const attempt = {
    revision: 1,
    who: 'agent',
    result: 'North report',
    note: null,
    answer: null,
    model: 'Swift',
    cost_micro: 100,
    files: [file],
  }
  const hub = await open('/board', {
    [`GET ${path}`]: [
      detail(waiting, { can_edit: false, comments: [question] }),
      detail({ ...card, status: 'review', revision: 1 }, { can_edit: false, attempts: [attempt] }),
      detail({ ...card, status: 'done', revision: 1 }, { can_edit: false, attempts: [attempt] }),
    ],
    [`POST ${path}/comments`]: [json({ replayed: false })],
    [`POST ${path}/actions`]: [json({ replayed: false })],
  })
  await page.get('[data-id="t1"] a').trigger('click')
  await vi.waitFor(() => expect(page.findComponent(TaskThread).exists()).toBe(true))
  const thread = page.getComponent(TaskThread)
  expect(thread.text()).toContain(question.text)
  expect(thread.text()).not.toContain('Visible to the team')
  await thread.get('[aria-label="Answer"]').setValue('North')
  await thread.get('li form').trigger('submit')
  await flushPromises()
  expect(hub.to('POST', `${path}/comments`)[0]?.body).toEqual({
    action: 'answer',
    id: 'q1',
    text: 'North',
  })
  const body = page.getComponent(TaskContent)
  expect(body.get('article').text()).toContain('North report')
  expect(body.get('a[download="chart.csv"]').attributes('href')).toBe(
    '/api/v1/sessions/work%2F1/files/f1',
  )
  await body
    .findAll('button')
    .find((button) => button.text() === 'Accept')!
    .trigger('click')
  await flushPromises()
  expect(hub.to('POST', `${path}/actions`)[0]?.body).toEqual({ action: 'accept', revision: 1 })
  expect(body.text()).toContain('done')
})

it('opens the approval in the private conversation from a direct link to the card', async () => {
  const task = { ...card, status: 'running', asks: 'approval', waits_for_person: true }
  const run = { state: 'waiting', conversation: 'work/2', started_by: 'p1', turn_id: 'r2' }
  await open('/board/t1', {
    [`GET ${board}/t1`]: [detail(task, { can_edit: false, run })],
  })
  await vi.waitFor(() => expect(page.text()).toContain('Waiting for an answer'))
  expect(page.get('a[href="/app/c/work%2F2"]').text()).toBe('in its conversation')
  expect(page.get('a[href="/app/board"]').text()).toBe('My board')
})

it('links an idea to a chat plan in the graph without a project', async () => {
  const path = `${board}/idea/actions`
  const linked = { ...idea, status: 'todo', waits_for: [plan.id] }
  const hub = await open('/board?view=graph', {
    [`GET ${board}`]: [json({ tasks: [plan, idea] }), json({ tasks: [plan, linked] })],
    [`POST ${path}`]: [json({ replayed: false })],
  })
  expect(page.find('[aria-label="Project completion card"]').exists()).toBe(false)
  await page.get(`[aria-label="Link from ${plan.title}"]`).trigger('click')
  await page.get(`[aria-label="Link to ${idea.title}"]`).trigger('click')
  await flushPromises()
  expect(hub.to('POST', path)[0]?.body).toEqual({ action: 'link', waits_for: [plan.id] })
  expect(page.get('[data-card="plan"]').text()).toContain('Blocks 1')
  expect(page.get('[data-card="idea"]').text()).toContain(`Waits for: ${plan.title}`)
})
