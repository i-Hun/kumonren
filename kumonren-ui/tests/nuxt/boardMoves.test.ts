import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import AgentStart from '~/components/AgentStart.vue'
import BoardColumn from '~/components/BoardColumn.vue'
import TaskActions from '~/components/TaskActions.vue'
import TaskEdit from '~/components/TaskEdit.vue'
import TaskPlan from '~/components/TaskPlan.vue'
import TaskSlideover from '~/components/TaskSlideover.vue'
import TaskThread from '~/components/TaskThread.vue'
import { useTeamBoard } from '~/composables/useTeamBoard'
import TaskPage from '~/pages/teams/[team]/board/[task].vue'
import BoardPage from '~/pages/teams/[team]/board/index.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, noAnswer, refused } from '../hubStandIn'

const task = {
  id: 't1',
  title: 'Write the report',
  status: 'ready' as const,
  assignee: 'p1',
  assignment: 3,
  revision: 2,
  model: 'Swift',
  model_source: 'card' as const,
  waits_for: [],
  block: null,
  review_required: false,
  comment_count: 0,
  priority: 'normal' as const,
}
const board = '/api/v1/teams/ops/board'
let page: VueWrapper

afterEach(() => {
  page.unmount()
  vi.unstubAllGlobals()
})

it('groups ready and waiting cards, hides cancelled cards and refreshes an idle board', async () => {
  const cancelled = { ...task, status: 'cancelled', title: 'Withdrawn', id: 'c' }
  const done = { ...task, status: 'done', title: 'Research', id: 'd', comment_count: 1 }
  const waiting = { ...task, status: 'todo', title: 'Publish', waits_for: ['d', 't1'], id: 'p' }
  const hub = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1' })],
    [`GET ${board}/model`]: [json({ model: null, models: ['Swift'], can_edit: true })],
    [`GET ${board}`]: [
      json({ tasks: [task, waiting, cancelled, done] }),
      json({ tasks: [waiting, task, cancelled, done] }),
      json({ tasks: [{ ...waiting, status: 'ready' }, { ...task, status: 'done' }, done] }),
    ],
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  page = await mountSuspended(BoardPage, { route: '/teams/ops/board' })
  await flushPromises()
  expect(page.findAll('h2').map((h) => h.text())).toEqual([
    'To do',
    'Running',
    'Blocked',
    'Review',
    'Done',
  ])
  const titles = () => page.findAll('section[aria-label="To do"] a').map((link) => link.text())
  expect(titles()).toEqual(['Write the report', 'Publish'])
  expect(page.get('[data-id="d"]').text()).toContain('1 comment')
  expect(page.get('[data-id="t1"]').text()).toContain('0 comments')
  expect(page.get('[data-id="p"] p').text()).toBe('Waits for: Write the report')
  expect(page.text()).not.toContain('Withdrawn')
  await page
    .findAll('button')
    .find((button) => button.text() === 'Show cancelled')!
    .trigger('click')
  expect(page.text()).toContain('Withdrawn')
  await vi.waitFor(() => expect(titles()).toEqual(['Publish', 'Write the report']), {
    timeout: 6000,
  })
  expect(hub.to('GET', board)[1]?.headers.get('x-unattended')).toBe('1')
  await vi.waitFor(() => expect(titles()).toEqual(['Publish']), { timeout: 6000 })
  expect(page.get('[data-id="p"]').text()).not.toContain('Waits for:')
})

const detail = json({
  task: { ...task, body: 'Report' },
  comments: [],
  can_edit: false,
  attempts: [],
  run: null,
  plan: { mode: 'classic' },
  cycles: [],
  cost_micro: 0,
})
const first = { ...task, id: 'b', title: 'Research' }
const next = { ...task, id: 'c', title: 'Proofread' }
const initial = json({ tasks: [task, first] })
const updated = json({ tasks: [task, { ...first, status: 'cancelled' }, next] })

async function openTask(panel: boolean, lists: Parameters<typeof hubStandIn>[0][string]) {
  const hub = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1' })],
    [`GET ${board}/model`]: [json({ model: null, models: ['Swift'], can_edit: true })],
    [`GET ${board}`]: lists,
    [`GET ${board}/t1`]: [detail],
    [`POST ${board}/t1/actions`]: [json({ task, replayed: false })],
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  page = panel
    ? await mountSuspended(BoardPage, { route: '/teams/ops/board' })
    : await mountSuspended(TaskPage, { route: '/teams/ops/board/t1' })
  await flushPromises()
  if (panel) await page.get('[data-id="t1"] a').trigger('click')
  await vi.waitFor(() => expect(page.findComponent(TaskActions).exists()).toBe(true))
  const actions = page.getComponent(TaskActions)
  const button = (label: string) => actions.findAll('button').find((b) => b.text() === label)!
  async function choose(id: string, title: string) {
    actions.getComponent({ name: 'USelect' }).vm.$emit('update:modelValue', id)
    await flushPromises()
    expect(actions.get('[aria-label="Task to wait for"]').text()).toContain(title)
  }
  const submit = (label: string) =>
    actions
      .findAll('form')
      .find((form) => form.text().includes(label))!
      .trigger('submit')
  return { hub, choose, button, submit }
}

it.each(['panel', 'page'])(
  'refreshes dependencies in an idle %s and clears a cancelled choice',
  async (view) => {
    let changed = false
    const { hub, choose, button, submit } = await openTask(view === 'panel', [
      () => (changed ? updated() : initial()),
    ])
    await choose('b', 'Research')
    expect(button('Wait for it').attributes('disabled')).toBeUndefined()
    changed = true
    await vi.waitFor(() => expect(button('Wait for it').attributes('disabled')).toBeDefined(), {
      timeout: 8000,
    })
    const reads = hub.to('GET', board)
    expect(reads.filter((r) => !r.headers.has('x-unattended'))).toHaveLength(1)
    expect(reads.at(-1)?.headers.get('x-unattended')).toBe('1')
    await choose('c', 'Proofread')
    await submit('Wait for it')
    await flushPromises()
    expect(hub.to('POST', `${board}/t1/actions`).map((r) => r.body)).toEqual([
      { action: 'link', waits_for: ['c'] },
    ])
  },
)

it('ignores a delayed dependency list after a foreground task update', async () => {
  const late = Promise.withResolvers<Response>()
  const { hub, choose, button, submit } = await openTask(false, [
    initial,
    () => late.promise,
    updated,
  ])
  await vi.waitFor(() => expect(hub.to('GET', board)).toHaveLength(2), { timeout: 8000 })
  await submit('Assign')
  await vi.waitFor(() => expect(hub.to('GET', board)).toHaveLength(3))
  await choose('c', 'Proofread')
  late.resolve(initial())
  await flushPromises()
  expect(button('Wait for it').attributes('disabled')).toBeUndefined()
  expect(page.get('[aria-label="Task to wait for"]').text()).toContain('Proofread')
})

it('never carries a draft into another task in the same panel', async () => {
  const a = { ...task, assignee: 'agent' }
  const b = { ...first, assignee: 'agent' }
  const shown = (card: typeof a) =>
    json({
      task: { ...card, body: card.title },
      comments: [],
      can_edit: true,
      attempts: [],
      run: null,
      plan: { mode: 'classic', start_at: null, start_note: null },
      cycles: [],
      cost_micro: 0,
    })
  const hub = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1' })],
    [`GET ${board}/model`]: [json({ model: null, models: ['Swift'], can_edit: true })],
    [`GET ${board}`]: [json({ tasks: [a, b] })],
    [`GET ${board}/t1`]: [shown(a)],
    [`GET ${board}/b`]: [shown(b)],
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  page = await mountSuspended(TaskSlideover, { props: { board: useTeamBoard('ops'), task: a } })
  await vi.waitFor(() => expect(page.findComponent(TaskPlan).exists()).toBe(true))
  const start = () => page.getComponent(TaskPlan).get<HTMLInputElement>('[aria-label="Start at"]')
  await start().setValue('2027-01-02T10:30')
  const comment = () =>
    page.getComponent(TaskThread).get<HTMLTextAreaElement>('[aria-label="Comment"]')
  await comment().setValue('For task A only')
  await page.getComponent(TaskEdit).get('button').trigger('click')
  await page.getComponent(TaskEdit).get('[aria-label="Body"]').setValue('Unsaved body')
  await vi.waitFor(() => expect(hub.to('GET', `${board}/t1`)).toHaveLength(2), { timeout: 8000 })
  await flushPromises()
  expect(comment().element.value).toBe('For task A only')
  expect(
    page.getComponent(TaskEdit).get<HTMLTextAreaElement>('[aria-label="Body"]').element.value,
  ).toBe('Unsaved body')
  await page.setProps({ task: b })
  await vi.waitFor(() => expect(document.body.textContent).toContain(b.title))
  await flushPromises()
  expect(start().element.value).toBe('')
  expect(comment().element.value).toBe('')
  expect(page.getComponent(TaskEdit).find('[aria-label="Body"]').exists()).toBe(false)
  expect(document.body.textContent).not.toContain(a.title)
})

it('keeps the model shown in a move confirmation across a refresh and asks again on conflict', async () => {
  const before = { ...task, assignee: 'agent' }
  const after = { ...before, model: 'Atlas' }
  let current = before
  const action = `${board}/t1/actions`
  const hub = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1' })],
    [`GET ${board}/model`]: [json({ model: null, models: ['Swift', 'Atlas'], can_edit: false })],
    [`GET ${board}`]: [() => json({ tasks: [current] })()],
    [`POST ${action}`]: [refused('task_model_changed', 409), json({ replayed: false })],
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  page = await mountSuspended(BoardPage, { route: '/teams/ops/board' })
  await flushPromises()
  async function ask() {
    page.getComponent(BoardColumn).vm.$emit('move', { task: current, action: 'start' })
    await vi.waitFor(() => expect(page.findComponent(AgentStart).exists()).toBe(true))
    return page.getComponent(AgentStart)
  }
  const prompt = await ask()
  current = after
  document.dispatchEvent(new Event('visibilitychange'))
  await vi.waitFor(() => expect(page.get('[data-id="t1"]').text()).toContain('Atlas'))
  expect(prompt.text()).toContain('Swift')
  expect(hub.to('POST', action)).toEqual([])
  await prompt.get('button').trigger('click')
  await flushPromises()
  expect(hub.to('POST', action).map((r) => r.body)).toEqual([
    { action: 'start', revision: 2, assignment: 3, model: 'Swift' },
  ])
  expect(page.text()).toContain('The card model changed')
  expect(page.findComponent(AgentStart).exists()).toBe(false)
  const { locale } = useNuxtApp().$i18n
  const original = locale.value
  try {
    locale.value = 'ru'
    await flushPromises()
    expect(page.text()).toContain('Модель карточки изменилась')
    const retry = await ask()
    expect(retry.text()).toContain('Atlas')
    expect(retry.text()).toContain('Запуск агента расходует ваш бюджет. Запустить сейчас?')
    expect(retry.get('button').text()).toBe('Запустить агента')
    await retry.get('button').trigger('click')
    await flushPromises()
    expect(hub.to('POST', action)[1]?.body).toMatchObject({ action: 'start', model: 'Atlas' })
  } finally {
    locale.value = original
  }
})

it('treats the same move after reconciliation and an inverse as a new press', async () => {
  const second = { ...task, id: 't2', title: 'Publish' }
  const before = json({ tasks: [task, second] })
  const after = json({ tasks: [second, task] })
  const order = `${board}/t2/order`
  const action = `${board}/t1/actions`
  const hub = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1' })],
    [`GET ${board}/model`]: [json({ model: null, models: ['Swift'], can_edit: true })],
    [`GET ${board}`]: [before, noAnswer, after, before, after],
    [`POST ${order}`]: [noAnswer, noAnswer, json({ replayed: false })],
    [`POST ${action}`]: [noAnswer],
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  page = await mountSuspended(BoardPage, { route: '/teams/ops/board' })
  await flushPromises()
  const column = page.getComponent(BoardColumn)
  async function move(side: 'before' | 'after') {
    column.vm.$emit('move', { task: second, order: { column: 'todo', anchor: task.id, side } })
    await flushPromises()
  }
  const keys = (path: string) =>
    hub.to('POST', path).map((request) => request.headers.get('idempotency-key'))
  await move('before')
  await move('before')
  expect(keys(order)[0]).toBeTruthy()
  expect(keys(order)[1]).toBe(keys(order)[0])
  await move('after')
  await move('before')
  expect(keys(order)).toHaveLength(4)
  expect(keys(order)[3]).not.toBe(keys(order)[0])

  for (let press = 0; press < 2; press++) {
    column.vm.$emit('move', { task, action: 'start' })
    await flushPromises()
  }
  expect(keys(action)[0]).toBeTruthy()
  expect(keys(action)[1]).toBe(keys(action)[0])
})
