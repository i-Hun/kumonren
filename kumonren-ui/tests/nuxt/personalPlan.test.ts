import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import { RouterView } from 'vue-router'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json } from '../hubStandIn'

const board = '/api/v1/board'
const card = {
  id: 'a',
  title: 'Collect sources',
  body: 'All of them.',
  status: 'done',
  assignee: 'agent',
  assignment: 1,
  revision: 1,
  model: 'Swift',
  model_source: 'card',
  waits_for: [] as string[],
  block: null,
  review_required: false,
  comment_count: 0,
  lease_expired: false,
}
const second = { ...card, id: 'b', title: 'Compare them', status: 'todo', revision: 0 }
const project = {
  ...second,
  id: 'p',
  title: 'Market report',
  waits_for: ['a', 'b'],
  review_required: true,
}
const plan = { project: 'p', title: 'Market report', cards: ['b', 'p'] }
let page: VueWrapper

afterEach(async () => {
  await useNuxtApp().$i18n.setLocale('en')
  page?.unmount()
  document.body.innerHTML = ''
  vi.unstubAllGlobals()
})

function listed(plans: object[], ask = true) {
  return json({ tasks: [card, second, project], plans, ask_before_plan: ask })
}

async function open(routes: Parameters<typeof hubStandIn>[0] = {}) {
  const hub = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1' })],
    [`GET ${board}/model`]: [json({ model: null, models: ['Swift'], can_edit: true })],
    [`GET ${board}`]: [listed([plan])],
    ...routes,
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  page = await mountSuspended(RouterView, { route: '/board' })
  await flushPromises()
  return hub
}

function button(label: string) {
  return page.findAll('button').find((item) => item.text() === label)!
}

it('shows a held plan above the board and marks its cards', async () => {
  await open()
  const banner = page.get('[aria-label="Plans waiting for your start"]')
  expect(banner.text()).toContain('Market report')
  expect(banner.text()).toContain('2 cards')
  expect(page.get('[data-id="b"]').text()).toContain('Waits for your start')
  expect(page.get('[data-id="a"]').text()).not.toContain('Waits for your start')
  expect(page.get('[data-id="p"]').text()).toContain('1 of 2 done')
  await button('Show graph').trigger('click')
  await flushPromises()
  await vi.waitFor(() => expect(page.find('[data-card="p"]').exists()).toBe(true))
})

it('starts a held plan', async () => {
  const hub = await open({
    [`GET ${board}`]: [listed([plan]), listed([])],
    [`POST ${board}/plans/p`]: [json({})],
  })
  await button('Start plan').trigger('click')
  await flushPromises()
  expect(hub.to('POST', `${board}/plans/p`).map((request) => request.body)).toEqual([
    { action: 'start' },
  ])
  expect(page.find('[aria-label="Plans waiting for your start"]').exists()).toBe(false)
})

it('discards a plan only after it is confirmed', async () => {
  const hub = await open({ [`POST ${board}/plans/p`]: [json({})] })
  await button('Discard').trigger('click')
  await flushPromises()
  expect(hub.to('POST', `${board}/plans/p`)).toEqual([])
  const confirm = [...document.querySelectorAll('button')].find(
    (item) => item.textContent?.trim() === 'Discard plan',
  )!
  confirm.click()
  await flushPromises()
  expect(hub.to('POST', `${board}/plans/p`).map((request) => request.body)).toEqual([
    { action: 'discard' },
  ])
})

it('says why the hub refused to start a plan', async () => {
  await open({ [`POST ${board}/plans/p`]: [json({ error: 'unavailable' }, 503)] })
  await button('Start plan').trigger('click')
  await flushPromises()
  expect(page.find('[role="alert"]').exists()).toBe(true)
})

it('stops asking before a plan starts', async () => {
  const hub = await open({
    [`GET ${board}`]: [listed([]), listed([], false)],
    [`POST ${board}/plans`]: [json({})],
  })
  const ask = page.get('[role="switch"]')
  expect(ask.attributes('aria-checked')).toBe('true')
  await ask.trigger('click')
  await flushPromises()
  expect(hub.to('POST', `${board}/plans`).map((request) => request.body)).toEqual([{ ask: false }])
  expect(page.get('[role="switch"]').attributes('aria-checked')).toBe('false')
})

it('shows the plan banner and marks in the chosen language and switches back', async () => {
  await open()
  const i18n = useNuxtApp().$i18n
  await i18n.setLocale('ru')
  await flushPromises()
  const banner = page.get('[aria-label="Планы, ожидающие вашего запуска"]')
  expect(banner.text()).toContain('Market report')
  expect(banner.text()).toContain('2 карточки')
  expect(banner.text()).not.toMatch(/cards|Show graph|Start plan|Discard/)
  expect(page.get('[data-id="b"]').text()).toContain('Ждёт вашего запуска')
  expect(page.get('[data-id="p"]').text()).toContain('Готово 1 из 2')
  expect(page.text()).toContain('Спрашивать перед запуском плана')
  await button('Отменить план').trigger('click')
  await flushPromises()
  expect(document.body.textContent).toContain('Отменить план: Market report')
  expect(document.body.textContent).toContain('Это действие необратимо.')
  expect(document.body.textContent).toContain('Оставить')
  await i18n.setLocale('en')
  await flushPromises()
  expect(document.body.textContent).toContain('Discard the plan: Market report')
  expect(page.get('[data-id="p"]').text()).toContain('1 of 2 done')
})

// The hub refuses these calls without a key, so the real adapter has to send one.
const key = /^[A-Za-z0-9_-]{1,64}$/

it.each([
  ['start', `${board}/plans/p`],
  ['discard', `${board}/plans/p`],
  ['ask', `${board}/plans`],
])('keys a %s request and keeps the key until the hub answers', async (press, path) => {
  const hub = await open({
    [`POST ${path}`]: [json({ error: 'unavailable' }, 503), json({}), json({})],
  })
  const once = async () => {
    if (press === 'start') await button('Start plan').trigger('click')
    else if (press === 'ask') await page.get('[role="switch"]').trigger('click')
    else {
      await button('Discard').trigger('click')
      await flushPromises()
      ;[...document.querySelectorAll('button')]
        .find((item) => item.textContent?.trim() === 'Discard plan')!
        .click()
    }
    await flushPromises()
  }
  await once()
  await once()
  await once()
  const [first, retry, next] = hub
    .to('POST', path)
    .map((request) => request.headers.get('idempotency-key'))
  expect(first).toMatch(key)
  expect(retry).toBe(first)
  expect(next).toMatch(key)
  expect(next).not.toBe(first)
})
