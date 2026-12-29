import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import AgentsPage from '~/pages/agents/index.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, refused } from '../hubStandIn'

afterEach(() => vi.unstubAllGlobals())

it('translates a failed rights lookup and the permissions after retry without changing access', async () => {
  const path = '/api/v1/written-agents'
  const visible = {
    scope: 'company',
    name: 'viewer',
    agent: 'company/viewer',
    description: 'Check отчёт',
    may_invoke: false,
    may_edit: false,
  }
  const hub = hubStandIn({
    'GET /api/v1/me': [
      json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key', language: 'en' }),
    ],
    'GET /api/v1/skills': [json({ in_use: [], written: [] })],
    'GET /api/v1/agent-templates': [json({ templates: [] })],
    [`GET ${path}`]: [
      refused('try_again', 503),
      json({
        agents: [
          visible,
          { ...visible, name: 'runner', agent: 'company/runner', may_invoke: true },
          { ...visible, name: 'editor', agent: 'company/editor', may_edit: true },
        ],
      }),
    ],
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  const { locale } = useNuxtApp().$i18n
  const page = await mountSuspended(AgentsPage)
  try {
    await vi.waitFor(() =>
      expect(page.get('[role="alert"]').text()).toContain('The hub cannot do this right now.'),
    )
    expect(page.get('[role="alert"] button').text()).toBe('Read again')
    locale.value = 'ru'
    await flushPromises()
    expect(page.get('[role="alert"]').text()).toContain('Сейчас хаб не может выполнить запрос.')
    const retry = page.get('[role="alert"] button')
    expect(retry.text()).toBe('Загрузить снова')
    await retry.trigger('click')
    await flushPromises()
    const rows = page.findAll('li')
    expect(rows[0]!.text()).toContain('Только просмотр')
    expect(rows[0]!.find('a').exists()).toBe(false)
    expect(rows[1]!.get('a').text()).toBe('runner')
    expect(rows[1]!.text()).toContain('Можно запускать')
    expect(rows[1]!.text()).not.toContain('Можно редактировать')
    expect(rows[2]!.get('a').text()).toBe('editor')
    expect(rows[2]!.text()).toContain('Можно редактировать')
    expect(rows[2]!.text()).not.toContain('Можно запускать')
    expect(page.text()).toContain('не даёт доступа к подключениям')
    expect(page.text()).toContain(visible.description)
    locale.value = 'en'
    await flushPromises()
    expect(rows[0]!.text()).toContain('Visible only')
    expect(rows[0]!.find('a').exists()).toBe(false)
    expect(rows[1]!.text()).toContain('Can invoke')
    expect(rows[2]!.text()).toContain('Can edit')
    expect(page.text()).toContain('Seeing an agent gives no access to connections.')
    expect(hub.to('GET', path)).toHaveLength(2)
  } finally {
    locale.value = 'en'
    page.unmount()
  }
})
