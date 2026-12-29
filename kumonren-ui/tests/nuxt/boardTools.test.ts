import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import { RouterView } from 'vue-router'
import TaskCreate from '~/components/TaskCreate.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json } from '../hubStandIn'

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
  page = await mountSuspended(RouterView, { route })
  await flushPromises()
  return hub
}

const shown = () =>
  page.findAll('[data-column] [data-id]').map((item) => item.attributes('data-id'))
const button = (name: string) => page.findAll('button').find((item) => item.text() === name)!

it('keeps the filters in the address, over every view, and clears them', async () => {
  await open('/board?q=kazan')
  const router = useRouter()
  expect(shown()).toEqual(['t1', 't3'])
  expect(page.get<HTMLInputElement>('[aria-label="Search cards"]').element.value).toBe('kazan')
  await button('Table').trigger('click')
  await vi.waitFor(() => expect(page.find('table').exists()).toBe(true))
  expect(router.currentRoute.value.query).toEqual({ q: 'kazan', view: 'table' })
  expect(page.find('table').text()).toContain('Old invoice')
  expect(page.find('table').text()).not.toContain('Call the bank')
  await page.get('[aria-label="Search cards"]').setValue('nothing like it')
  await vi.waitFor(() => expect(router.currentRoute.value.query.q).toBe('nothing like it'))
  expect(page.text()).toContain('No card matches the filters.')
  await button('Clear filters').trigger('click')
  await vi.waitFor(() => expect(router.currentRoute.value.query).toEqual({ view: 'table' }))
  expect(page.find('table').text()).toContain('Call the bank')
})

it('filters by state and assignee from the address', async () => {
  await open('/board?state=done&assignee=p1')
  expect(shown()).toEqual(['t3'])
})

it('shows a priority on the card and in the table', async () => {
  await open('/board')
  expect(page.get('[data-id="t2"]').text()).toContain('urgent')
  expect(page.get('[data-id="t1"]').text()).not.toContain('normal')
  await button('Table').trigger('click')
  await vi.waitFor(() => expect(page.find('table').exists()).toBe(true))
  expect(page.find('table').text()).toContain('urgent')
})

it('creates a card with the priority chosen for it', async () => {
  const hub = await open('/board?view=table', {
    [`POST ${board}`]: [json({ task: card, replayed: false })],
  })
  await page.get('[aria-label="Title"]').setValue('Check dates')
  page
    .getComponent(TaskCreate)
    .findAllComponents({ name: 'USelect' })
    .at(-1)!
    .vm.$emit('update:modelValue', 'high')
  await page.getComponent(TaskCreate).get('form').trigger('submit')
  await flushPromises()
  expect(hub.to('POST', board)[0]?.body).toMatchObject({ priority: 'high' })
})

it('keeps typed words that read like the placeholder of a select', async () => {
  await open('/board')
  await page.get('[aria-label="Search cards"]').setValue('any')
  await vi.waitFor(() => expect(useRouter().currentRoute.value.query).toEqual({ q: 'any' }))
})
