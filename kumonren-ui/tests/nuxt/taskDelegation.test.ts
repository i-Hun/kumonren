import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import TaskPage from '~/pages/teams/[team]/board/[task].vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json } from '../hubStandIn'

const board = '/api/v1/teams/ops/board'
const one = `${board}/t1`
const sessions = '/api/v1/teams/ops/sessions'
const task = {
  id: 't1',
  title: 'Compare the reports',
  body: 'Both years.',
  status: 'running',
  assignee: 'agent',
  assignment: 1,
  revision: 1,
  comment_count: 0,
  review_required: false,
  waits_for: [],
  block: null,
}
const run = {
  conversation: 'task-1-a',
  turn_id: 'turn-a',
  state: 'running',
  live_turn_id: 'turn-a',
  followup: null,
  waits_on: null,
  tool: 'execute',
  model: 'Swift',
  seconds: 65,
  input_tokens: null,
  output_tokens: null,
  usage_incomplete: false,
  cost_micro: null,
  instructions: 'Read the first report.',
  progress: 'Halfway there',
  result: null,
  failure: null,
  files: [],
}
const node = (task_id: string, title: string, values: object | null) => ({
  task_id,
  title,
  status: 'running',
  current: task_id === 't1',
  run: values && { ...run, ...values },
})
const delegation = {
  lead: node('t1', 'Compare the reports', {
    conversation: 'task-1-lead',
    state: 'waiting',
    live_turn_id: 'turn-lead',
    waits_on: 'executors',
    instructions: null,
    progress: null,
    tool: null,
  }),
  parts: [
    node('p1', 'First report', {}),
    node('p2', 'Second report', {
      conversation: 'task-1-b',
      turn_id: 'turn-b',
      state: 'stopped',
      live_turn_id: null,
      input_tokens: 1200,
      output_tokens: 34,
      usage_incomplete: true,
      failure: 'limit_reached',
      tool: null,
      progress: null,
    }),
    node('p3', 'Of another person', null),
  ],
}
const shown = json({
  task,
  comments: [],
  can_edit: false,
  attempts: [],
  run: null,
  plan: {
    mode: 'classic',
    criterion: null,
    check_command: null,
    max_cycles: null,
    budget_micro: null,
    deadline: null,
    start_at: null,
    start_note: null,
  },
  cycles: [],
  cost_micro: 0,
  stop_reason: null,
  delegation,
})

let page: VueWrapper

afterEach(() => {
  page?.unmount()
  useNuxtApp().$i18n.locale.value = 'en'
  vi.unstubAllGlobals()
})

async function open() {
  const hub = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1' })],
    [`GET ${board}`]: [json({ tasks: [] })],
    [`GET ${board}/model`]: [json({ model: null, models: ['Swift'], can_edit: true })],
    [`GET ${one}`]: [shown],
    [`POST ${sessions}/task-1-a/turns/turn-a/stop`]: [json({ state: 'stopping' })],
    [`POST ${sessions}/task-1-a/messages`]: [json({ replayed: false }, 202)],
    [`POST ${sessions}/task-1-b/messages`]: [json({ error: 'try_again' }, 503)],
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  page = await mountSuspended(TaskPage, { route: '/teams/ops/board/t1' })
  await flushPromises()
  return hub
}

const rows = () => page.findAll('article')

describe('split work on a task', () => {
  it('shows the lead and each executor with what is known about it', async () => {
    await open()
    const [lead, first, second, private_] = rows()
    expect(lead!.text()).toContain('Waits for its executors')
    expect(lead!.find('form').exists()).toBe(false)
    expect(first!.text()).toContain('Halfway there')
    expect(first!.text()).toContain('1 min 5 s')
    expect(first!.text()).toContain('not reported')
    expect(second!.text()).toContain('1,200 in, 34 out (incomplete)')
    expect(second!.text()).toContain('The spending limit is used up.')
    expect(second!.text()).toContain('The lead does not receive the new result.')
    expect(private_!.text()).toContain('Only the person who started this work')
    expect(private_!.find('button').exists()).toBe(false)
    useNuxtApp().$i18n.locale.value = 'ru'
    await flushPromises()
    expect(rows()[1]!.text()).toContain('не сообщены')
  })

  it('stops and steers the live turn of one executor', async () => {
    const hub = await open()
    const first = rows()[1]!
    await first.find('input').setValue('Check the appendix')
    await first.find('form').trigger('submit')
    await flushPromises()
    expect(hub.to('POST', `${sessions}/task-1-a/messages`)[0]!.body).toEqual({
      text: 'Check the appendix',
    })
    await first.find('[aria-label="Stop First report"]').trigger('click')
    await flushPromises()
    expect(hub.to('POST', `${sessions}/task-1-a/turns/turn-a/stop`)).toHaveLength(1)
  })

  it('keeps the words and the retry key when the hub does not take them', async () => {
    const hub = await open()
    const second = rows()[2]!
    await second.find('input').setValue('Go on')
    await second.find('form').trigger('submit')
    await flushPromises()
    await second.find('form').trigger('submit')
    await flushPromises()
    const sent = hub.to('POST', `${sessions}/task-1-b/messages`)
    expect(sent).toHaveLength(2)
    expect(sent[1]!.headers.get('idempotency-key')).toBe(sent[0]!.headers.get('idempotency-key'))
    expect(second.find('input').element.value).toBe('Go on')
  })
})
