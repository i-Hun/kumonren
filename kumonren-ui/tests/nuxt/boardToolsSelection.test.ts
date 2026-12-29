import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import { RouterView } from 'vue-router'
import BoardGraph from '~/components/BoardGraph.vue'
import BulkActions from '~/components/BulkActions.vue'
import TaskSlideover from '~/components/TaskSlideover.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, refused } from '../hubStandIn'

const board = '/api/v1/board'
const card = {
  id: 't1',
  title: 'Write the report',
  body: 'Figures for Kazan.',
  status: 'ready',
  assignee: 'p1',
  assignment: 3,
  revision: 2,
  model: 'Swift',
  model_source: 'card',
  waits_for: [],
  block: null,
  review_required: false,
  comment_count: 0,
  lease_expired: false,
  priority: 'normal',
}
const urgent = { ...card, id: 't2', title: 'Call the bank', body: '', priority: 'urgent' }
const closed = { ...card, id: 't3', title: 'Old invoice', body: 'Kazan too.', status: 'done' }
let page: VueWrapper

afterEach(() => {
  page?.unmount()
  vi.unstubAllGlobals()
})

async function open(route: string, routes: Parameters<typeof hubStandIn>[0] = {}) {
  const hub = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1' })],
    [`GET ${board}/model`]: [json({ model: null, models: ['Swift'], can_edit: true })],
    [`GET ${board}`]: [json({ tasks: [card, urgent, closed] })],
    ...routes,
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  // Attached, so that focus can be followed.
  page = await mountSuspended(RouterView, { route, attachTo: document.body })
  await flushPromises()
  return hub
}

const shown = () =>
  page.findAll('[data-column] [data-id]').map((item) => item.attributes('data-id'))
const button = (name: string) => page.findAll('button').find((item) => item.text() === name)!

const bar = () => page.find('[aria-label="Bulk actions"]')
const box = (title: string, within = '') =>
  page.get(`${within} [role="checkbox"][aria-label="Select card ${title}"]`)
const select = async (...titles: string[]) => {
  for (const title of titles) await box(title).trigger('click')
}
const choose = async (value: string) => {
  page
    .getComponent(BulkActions)
    .getComponent({ name: 'USelect' })
    .vm.$emit('update:modelValue', value)
  await flushPromises()
}
const apply = async () => {
  await bar().get('form').trigger('submit')
  await flushPromises()
}
const view = async (name: 'Board' | 'Table' | 'Graph') => {
  await button(name).trigger('click')
  await flushPromises()
}

it('has no selection mode and no bar until a card is selected', async () => {
  await open('/board')
  expect(button('Select cards')).toBeUndefined()
  expect(bar().exists()).toBe(false)
  await select('Call the bank')
  expect(bar().text()).toContain('1 card selected')
  expect(page.get('[data-id="t2"]').classes()).toContain('ring-primary')
})

it('selects a card without opening it', async () => {
  await open('/board')
  await select('Write the report')
  await flushPromises()
  expect(page.findComponent(TaskSlideover).exists()).toBe(false)
  expect(useRouter().currentRoute.value.path).toBe('/board')
})

it('shares the selection with the table, where the checkbox is the first column', async () => {
  await open('/board')
  await select('Write the report')
  await choose('move:done')
  await view('Table')
  await vi.waitFor(() => expect(page.find('tbody tr').exists()).toBe(true))
  const row = page.findAll('tbody tr').find((row) => row.text().includes('Write the report'))!
  const first = row.findAll('td')[0]!
  expect(first.get('[role="checkbox"]').attributes('aria-checked')).toBe('true')
  expect(row.classes()).toContain('ring-primary')
  expect(page.get('thead th').text()).toBe('Select')
  await select('Call the bank')
  await view('Board')
  expect(box('Call the bank').attributes('aria-checked')).toBe('true')
  // The bar stayed mounted: the action is still chosen.
  expect(page.getComponent(BulkActions).getComponent({ name: 'USelect' }).props('modelValue')).toBe(
    'move:done',
  )
})

it('selects in the table and shows a refusal in its row', async () => {
  await open('/board?view=table', {
    [`POST ${board}/t1/actions`]: [refused('not_allowed', 409)],
  })
  await vi.waitFor(() => expect(page.find('tbody tr').exists()).toBe(true))
  const row = () => page.findAll('tbody tr').find((row) => row.text().includes('Write the report'))!
  await select('Write the report')
  expect(row().classes()).toContain('ring-primary')
  await choose('cancel')
  await apply()
  const reason = box('Write the report').attributes('aria-describedby')!
  expect(row().get(`[id="${reason}"]`).text()).not.toBe('')
  expect(box('Write the report').attributes('aria-checked')).toBe('true')
})

it('neither counts nor acts on a selected card that a filter hides', async () => {
  const hub = await open('/board', {
    [`POST ${board}/t1/actions`]: [json({ task: card, replayed: false })],
  })
  await select('Write the report', 'Call the bank')
  await page.get('[aria-label="Search cards"]').setValue('report')
  await vi.waitFor(() => expect(shown()).toEqual(['t1']))
  expect(bar().text()).toContain('1 card selected')
  await choose('cancel')
  await apply()
  expect(hub.to('POST', `${board}/t2/actions`)).toEqual([])
  expect(bar().exists()).toBe(false)
  await page.get('[aria-label="Search cards"]').setValue('')
  await vi.waitFor(() => expect(shown()).toHaveLength(3))
  expect(box('Call the bank').attributes('aria-checked')).toBe('true')
})

it('selects all shown cards and clears the selection, the note and the action', async () => {
  await open('/board')
  await select('Write the report')
  await choose('move:done')
  await page.get('[aria-label="Result or note"]').setValue('Counted.')
  await button('Select all').trigger('click')
  expect(bar().text()).toContain('3 cards selected')
  const clear = button('Clear').element as HTMLElement
  clear.focus()
  await button('Clear').trigger('click')
  await flushPromises()
  expect(bar().exists()).toBe(false)
  expect(box('Write the report').attributes('aria-checked')).toBe('false')
  // The focus does not fall to the page.
  expect(document.activeElement).not.toBe(document.body)
  expect(document.activeElement?.contains(box('Write the report').element)).toBe(true)
  await select('Call the bank')
  expect(page.getComponent(BulkActions).getComponent({ name: 'USelect' }).props('modelValue')).toBe(
    undefined,
  )
})

it('keeps the focus on the board when an applied action closes the bar', async () => {
  await open('/board', {
    [`POST ${board}/t2/actions`]: [json({ task: urgent, replayed: false })],
  })
  await select('Call the bank')
  await choose('cancel')
  ;(button('Apply').element as HTMLElement).focus()
  await apply()
  expect(bar().exists()).toBe(false)
  expect(document.activeElement?.contains(box('Call the bank').element)).toBe(true)
})

it('offers no selection in the graph', async () => {
  await open('/board')
  await select('Write the report')
  await view('Graph')
  await vi.waitFor(() => expect(page.findComponent(BoardGraph).exists()).toBe(true))
  expect(page.findAll('[role="checkbox"]')).toEqual([])
  expect(bar().exists()).toBe(false)
})

it('acts on every selected card and names the one that refused', async () => {
  const hub = await open('/board', {
    [`POST ${board}/t1/actions`]: [refused('not_allowed', 409)],
    [`POST ${board}/t2/actions`]: [json({ task: urgent, replayed: false })],
  })
  await select('Write the report', 'Call the bank')
  await choose('cancel')
  expect(bar().text()).toContain('2 cards selected')
  await apply()
  expect(hub.to('POST', `${board}/t2/actions`)[0]?.body).toEqual({
    action: 'cancel',
    revision: 2,
  })
  // The refused card says why on itself and stays selected; the other one does not.
  const reason = box('Write the report').attributes('aria-describedby')!
  expect(page.get(`[data-id="t1"] [id="${reason}"]`).text()).not.toBe('')
  expect(box('Write the report').attributes('aria-checked')).toBe('true')
  expect(box('Call the bank').attributes('aria-checked')).toBe('false')
  expect(box('Call the bank').attributes('aria-describedby')).toBeUndefined()
  expect(bar().text()).toContain('1 card selected')
  expect(bar().get('[aria-live="polite"]').text()).toBe('1 card refused')
  // Deselecting drops the reason.
  await select('Write the report')
  await select('Write the report')
  expect(box('Write the report').attributes('aria-describedby')).toBeUndefined()
})

it('speaks Russian in the bar and on a refused card', async () => {
  await open('/board', { [`POST ${board}/t1/actions`]: [refused('not_allowed', 409)] })
  const { locale } = useNuxtApp().$i18n
  const previous = locale.value
  try {
    locale.value = 'ru'
    await flushPromises()
    await page.get('[aria-label="Выбрать карточку Write the report"]').trigger('click')
    const panel = () => page.get('[aria-label="Групповые действия"]')
    expect(panel().text()).toContain('Выбрана 1 карточка')
    await choose('cancel')
    await panel().get('form').trigger('submit')
    await flushPromises()
    expect(panel().get('[aria-live="polite"]').text()).toBe('Отклонена 1 карточка')
  } finally {
    locale.value = previous
  }
})

it('moves and reassigns only what the board allows for each card', async () => {
  const hub = await open('/board', {
    [`POST ${board}/t1/actions`]: [json({ task: card, replayed: false })],
  })
  await select('Write the report', 'Old invoice')
  await choose('move:draft')
  expect(bar().text()).toContain('2 cards selected')
  await apply()
  expect(hub.to('POST', `${board}/t1/actions`)[0]?.body).toEqual({
    action: 'assign',
    assignee: 'draft',
    assignment: 3,
  })
  expect(hub.to('POST', `${board}/t3/actions`)).toEqual([])
  expect(page.get('[data-id="t3"]').text()).toContain('This card cannot move from Done to Drafts.')
  await select('Write the report')
  await choose('assign:agent')
  expect(bar().text()).toContain('2 cards selected')
  await apply()
  expect(hub.to('POST', `${board}/t1/actions`)[1]?.body).toEqual({
    action: 'assign',
    assignee: 'agent',
    assignment: 3,
    model: 'Swift',
  })
})

it('puts the lost focus back on Apply when the bar stays after a refusal', async () => {
  await open('/board', { [`POST ${board}/t1/actions`]: [refused('not_allowed', 409)] })
  await select('Write the report')
  await choose('cancel')
  const submit = button('Apply').element as HTMLElement
  submit.focus()
  await bar().get('form').trigger('submit')
  // A browser takes the focus from a button that is busy; happy-dom has to be made to.
  const elsewhere = document.body.appendChild(document.createElement('input'))
  elsewhere.focus()
  elsewhere.remove()
  expect(document.activeElement).toBe(document.body)
  await flushPromises()
  expect(bar().exists()).toBe(true)
  expect(document.activeElement).toBe(button('Apply').element)
})

it('does not act on a selected cancelled card that is hidden again', async () => {
  const hub = await open('/board', {
    [`GET ${board}`]: [json({ tasks: [card, { ...urgent, status: 'cancelled' }] })],
    [`POST ${board}/t1/actions`]: [json({ task: card, replayed: false })],
  })
  await button('Show cancelled').trigger('click')
  await flushPromises()
  await select('Write the report', 'Call the bank')
  await button('Hide cancelled').trigger('click')
  await flushPromises()
  expect(bar().text()).toContain('1 card selected')
  await choose('cancel')
  await apply()
  expect(hub.to('POST', `${board}/t1/actions`)).toHaveLength(1)
  expect(hub.to('POST', `${board}/t2/actions`)).toEqual([])
})

it('repeats a failed bulk action with the same retry key', async () => {
  const hub = await open('/board', {
    [`POST ${board}/t1/actions`]: [
      refused('unavailable', 503),
      json({ task: card, replayed: false }),
    ],
  })
  await select('Write the report')
  await choose('cancel')
  await apply()
  await apply()
  const keys = hub
    .to('POST', `${board}/t1/actions`)
    .map((request) => request.headers.get('idempotency-key'))
  expect(keys).toHaveLength(2)
  expect(keys[0]).toBeTruthy()
  expect(keys[1]).toBe(keys[0])
  expect(bar().exists()).toBe(false)
})
