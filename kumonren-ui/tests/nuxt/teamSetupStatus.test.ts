import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, expect, it, onTestFinished, vi } from 'vitest'
import App from '~/app.vue'
import { useChatStore } from '~/stores/chat'
import { useConversationsStore } from '~/stores/conversations'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, page } from '../hubStandIn'

afterEach(() => {
  useSessionStore().$patch({
    status: 'unknown',
    person: null,
    pagesOf: null,
    administrator: false,
    teamSetupAvailable: false,
    formKey: null,
  })
  useChatStore().forget()
  useConversationsStore().forget()
  clearNuxtState(['setup', 'spend', 'wiki'])
  vi.unstubAllGlobals()
})

it('only lets administrators see team setup checks, without editing them', async () => {
  const me = (administrator: boolean, form_key: string) =>
    json({
      person: { id: 'ada', name: 'Ada' },
      form_key,
      administrator,
      team_setup_available: true,
    })
  const hub = hubStandIn({
    'GET /api/v1/me': [me(true, 'key-1'), me(false, 'key-2')],
    'GET /api/v1/setup/status': [
      json({
        skipped: ['chat', 'public_address'],
        not_checked: ['sign_in'],
        unknown_settings: ['KUMONREN_ADMISION'],
      }),
    ],
    'GET /api/v1/agents': [
      json({ model: 'team-model', models: ['team-model'], teams: [], autonomy: 'full' }),
    ],
    'GET /api/v1/sessions': [page([])],
    'GET /api/v1/spend': [json({ company: true, teams: [], warnings: [] })],
    'GET /api/v1/wiki/settings': [
      json({
        installation: { enabled: false, may_change: false },
        personal: { enabled: false, may_change: false },
        teams: [],
      }),
    ],
  })
  vi.stubGlobal('fetch', hub.fetch)
  const app = await mountSuspended(App, { route: '/setup' })
  onTestFinished(() => app.unmount())
  await vi.waitFor(() => expect(app.text()).toContain('Chat was skipped.'))
  expect(app.find('nav a[href$="/setup"]').exists()).toBe(true)
  expect(app.text()).toContain('The public address was not checked.')
  expect(app.text()).toContain('The setup wizard did not test signing in.')
  expect(app.text()).toContain('KUMONREN_ADMISION')
  expect(app.find('form[data-test="model"]').exists()).toBe(false)
  expect(app.find('form[data-test="chat"]').exists()).toBe(false)
  await useSessionStore().load()
  await flushPromises()
  expect(app.text()).not.toContain('The setup wizard did not test signing in.')
  expect(app.find('nav a[href$="/setup"]').exists()).toBe(false)
  expect(hub.to('GET', '/api/v1/setup/status')).toHaveLength(1)
})
