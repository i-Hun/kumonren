import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { expect, it, vi } from 'vitest'
import BoardGraph from '~/components/BoardGraph.vue'
import BoardPage from '~/pages/teams/[team]/board/index.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, noAnswer } from '../hubStandIn'
import { boardPeople } from '../boardPeople'

it('translates visible and accessible graph labels in place without losing the link source', async () => {
  const { $i18n } = useNuxtApp()
  const locale = $i18n.locale
  const original = locale.value
  const task = {
    id: 'a',
    title: 'Draft',
    status: 'ready' as const,
    model: 'Swift',
    model_source: 'setting' as const,
    assignee: 'agent',
    waits_for: [],
    assignment: 0,
    revision: 0,
    block: null,
    review_required: false,
    comment_count: 0,
    priority: 'normal' as const,
  }
  const graph = await mountSuspended(BoardGraph, {
    props: {
      tasks: [task, { ...task, id: 'b', title: 'Publish' }],
      busy: false,
      people: boardPeople(),
      personal: false,
    },
  })
  try {
    expect(graph.get('[data-card="a"]').text()).toContain('Model: Swift · from setting')
    await graph.get('[aria-label="Link from Draft"]').trigger('click')
    locale.value = 'ru'
    await nextTick()
    expect(graph.text()).toContain('2 карточки · 1 шаг')
    expect(graph.get('[data-card="a"]').text()).toContain('готова')
    expect(graph.get('[data-card="a"]').text()).toContain('Модель: Swift')
    expect(graph.get('[data-card="a"]').text()).toContain('Исполнитель:')
    expect(graph.get('[data-card="a"]').text()).not.toContain('from setting')
    await graph.get('[aria-label="Связать с карточкой «Publish»"]').trigger('click')
    expect(graph.emitted('change')).toEqual([
      [{ id: 'b', action: { action: 'link', waits_for: ['a'] } }],
    ])
  } finally {
    locale.value = original
    graph.unmount()
  }
})

it('retries a lost link with the same key and shows only the confirmed dependencies', async () => {
  const board = '/api/v1/teams/ops/board'
  const first = {
    id: 'a',
    title: 'Draft',
    status: 'ready',
    model: null,
    model_source: null,
    assignee: 'agent',
    waits_for: [],
    assignment: 0,
    revision: 0,
    block: null,
    review_required: false,
    comment_count: 0,
  }
  const next = { ...first, id: 'b', title: 'Publish' }
  const hidden = { ...first, id: 'c', title: 'Discard', status: 'cancelled' }
  const linked = { ...next, waits_for: ['a'], status: 'todo' }
  const initial = json({ tasks: [first, next, hidden] })
  const hub = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key' })],
    [`GET ${board}/model`]: [json({ model: null, models: ['Swift'], can_edit: true })],
    [`GET ${board}`]: [initial, initial, json({ tasks: [first, linked, hidden] })],
    [`POST ${board}/b/actions`]: [noAnswer, json({ task: linked, replayed: false })],
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  const page = await mountSuspended(BoardPage, { route: '/teams/ops/board?view=graph' })
  try {
    await flushPromises()
    expect(page.text()).not.toContain('Discard')
    const link = async () => {
      await page.get('[aria-label="Link from Draft"]').trigger('click')
      await page.get('[aria-label="Link to Publish"]').trigger('click')
      await flushPromises()
    }
    await link()
    expect(page.text()).toContain('No answer from the hub')
    expect(page.text()).not.toContain('Blocks 1')
    await link()
    expect(page.text()).toContain('Blocks 1')
    expect(page.text()).not.toContain('No answer from the hub')
    const [lost, retry] = hub.to('POST', `${board}/b/actions`)
    expect(lost!.body).toEqual({ action: 'link', waits_for: ['a'] })
    const key = lost!.headers.get('idempotency-key')
    expect(key).toBeTruthy()
    expect(retry!.headers.get('idempotency-key')).toBe(key)
  } finally {
    page.unmount()
    vi.unstubAllGlobals()
  }
})
