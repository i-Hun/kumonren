import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import { RouterView } from 'vue-router'
import TaskCreate from '~/components/TaskCreate.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, refused } from '../hubStandIn'

const board = '/api/v1/board'
const card = {
  id: 't1',
  title: 'orders??',
  body: '',
  status: 'ready',
  assignee: 'agent',
  assignment: 1,
  revision: 0,
  model: 'Swift',
  model_source: 'card',
  waits_for: [],
  block: null,
  review_required: false,
  comment_count: 0,
  lease_expired: false,
  priority: 'normal',
}
const detail = {
  task: card,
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
  comments: [],
  can_edit: true,
  history: [
    { change: 'create', who: 'agent', at: 1_700_000_000, detail: null },
    { change: 'priority', who: 'p1', at: 1_700_000_100, detail: 'high' },
  ],
}
let page: VueWrapper

afterEach(() => {
  page?.unmount()
  vi.unstubAllGlobals()
})

function stand(routes: Parameters<typeof hubStandIn>[0]) {
  const hub = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1' })],
    [`GET ${board}/model`]: [json({ model: null, models: ['Swift'], can_edit: true })],
    [`GET ${board}`]: [json({ tasks: [card] })],
    [`GET ${board}/t1`]: [json(detail)],
    ...routes,
  })
  vi.stubGlobal('fetch', hub.fetch)
  return hub
}

async function open(routes: Parameters<typeof hubStandIn>[0] = {}) {
  const hub = stand(routes)
  await useSessionStore().load()
  page = await mountSuspended(RouterView, { route: '/board/t1' })
  await flushPromises()
  return hub
}

const button = (name: string) => page.findAll('button').find((item) => item.text() === name)

it('lists the files of a card and its history', async () => {
  await open({
    [`GET ${board}/t1/files`]: [
      json({ files: [{ id: 'f1', name: 'notes.txt', bytes: 5, turn_id: null }] }),
    ],
  })
  const link = page.get('a[download="notes.txt"]')
  expect(link.attributes('href')).toBe(`${board}/t1/files/f1`)
  const history = page.get('[aria-label="History of the card"]').text().replace(/\s+/g, ' ')
  expect(history).toContain('create by the agent')
  expect(history).toContain('priority high by me')
  expect(button('Attach file')).toBeDefined()
})

it('shows a proposal and changes nothing until it is accepted', async () => {
  const hub = await open({
    [`POST ${board}/t1/proposal`]: [
      json({ cards: [{ title: 'Count the orders', body: 'By city.' }] }),
    ],
    [`POST ${board}/t1/edit`]: [json({ task: card, replayed: false })],
  })
  await button('Suggest a clearer card')!.trigger('click')
  await flushPromises()
  expect(page.text()).toContain('Count the orders')
  expect(hub.to('POST', `${board}/t1/edit`)).toHaveLength(0)
  await button('Discard')!.trigger('click')
  expect(page.text()).not.toContain('Count the orders')
  await button('Suggest a clearer card')!.trigger('click')
  await flushPromises()
  await button('Accept')!.trigger('click')
  await flushPromises()
  expect(hub.to('POST', `${board}/t1/edit`)[0]!.body).toEqual({
    title: 'Count the orders',
    body: 'By city.',
  })
})

it('turns an accepted split into drafts that the card waits for', async () => {
  const hub = await open({
    [`POST ${board}/t1/proposal`]: [
      json({
        cards: [
          { title: 'Count', body: 'Orders' },
          { title: 'Report', body: 'Write it' },
        ],
      }),
    ],
    [`POST ${board}`]: [
      json({ task: { ...card, id: 'a' }, replayed: false }),
      json({ task: { ...card, id: 'b' }, replayed: false }),
    ],
    [`POST ${board}/t1/actions`]: [json({ task: card, replayed: false })],
  })
  await button('Suggest a clearer card')!.trigger('click')
  await flushPromises()
  await button('Accept')!.trigger('click')
  await flushPromises()
  expect(hub.to('POST', board).map((one) => one.body)).toEqual([
    { title: 'Count', body: 'Orders', assignee: 'draft', priority: 'normal', model: 'Swift' },
    { title: 'Report', body: 'Write it', assignee: 'draft', priority: 'normal', model: 'Swift' },
  ])
  expect(hub.to('POST', `${board}/t1/actions`)[0]!.body).toEqual({
    action: 'link',
    waits_for: ['a', 'b'],
  })
})

it('makes the cards of a split once when the link is refused and tried again', async () => {
  const hub = await open({
    [`POST ${board}/t1/proposal`]: [
      json({
        cards: [
          { title: 'Count', body: 'Orders' },
          { title: 'Report', body: 'Write it' },
        ],
      }),
    ],
    [`POST ${board}`]: [
      json({ task: { ...card, id: 'a' }, replayed: false }),
      json({ task: { ...card, id: 'b' }, replayed: false }),
    ],
    [`POST ${board}/t1/actions`]: [
      refused('not_allowed', 409),
      json({ task: card, replayed: false }),
    ],
  })
  await button('Suggest a clearer card')!.trigger('click')
  await flushPromises()
  await button('Accept')!.trigger('click')
  await flushPromises()
  await button('Accept')!.trigger('click')
  await flushPromises()
  expect(hub.to('POST', board)).toHaveLength(2)
  expect(hub.to('POST', `${board}/t1/actions`)).toHaveLength(2)
})

it('removes a file of the card', async () => {
  const hub = await open({
    [`GET ${board}/t1/files`]: [
      json({ files: [{ id: 'f1', name: 'keys.txt', bytes: 5, turn_id: null }] }),
      json({ files: [] }),
    ],
    [`DELETE ${board}/t1/files/f1`]: [() => new Response(null, { status: 204 })],
  })
  await page.get('[aria-label="Remove keys.txt"]').trigger('click')
  await flushPromises()
  expect(hub.to('DELETE', `${board}/t1/files/f1`)).toHaveLength(1)
  expect(page.find('a[download="keys.txt"]').exists()).toBe(false)
})

it('offers a start time on a personal card of the agent', async () => {
  await open()
  expect(page.find('[aria-label="Start at"]').exists()).toBe(true)
  expect(button('Change plan')).toBeUndefined()
})

it('creates a card of the agent that waits until a time', async () => {
  const hub = stand({ [`POST ${board}`]: [json({ task: card, replayed: false })] })
  await useSessionStore().load()
  const { usePersonalBoard } = await import('~/composables/usePersonalBoard')
  const Host = defineComponent({
    setup: () => {
      const personal = usePersonalBoard()
      void personal.models.load()
      return () => h(TaskCreate, { board: personal, tasks: [] })
    },
  })
  page = await mountSuspended(Host)
  await flushPromises()
  await page.get('[aria-label="Title"]').setValue('Later')
  await page.get('[role="radio"][value="agent"]').trigger('click')
  await page.getComponent({ name: 'CardModelSelect' }).vm.$emit('update:modelValue', 'Swift')
  await page.get('[aria-label="Start at"]').setValue('2030-01-02T03:04')
  await page.get('form').trigger('submit')
  await flushPromises()
  expect(hub.to('POST', board)[0]!.body).toMatchObject({
    start_at: Math.floor(new Date('2030-01-02T03:04').getTime() / 1000),
  })
})

it('says that the work waits for money and goes on by itself', async () => {
  const waits = {
    ...detail,
    task: { ...card, status: 'running' },
    limit_looks_again_at: '2026-12-24T13:30:00Z',
  }
  await open({ [`GET ${board}/t1`]: [json(waits)] })
  expect(page.text()).toContain('The spending limit is used up')
  expect(page.text()).toContain('It goes on by itself')
  expect(page.get('time[datetime="2026-12-24T13:30:00Z"]').text()).not.toBe('')
})
