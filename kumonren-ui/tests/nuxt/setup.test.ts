import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, describe, expect, it, onTestFinished, vi } from 'vitest'
import type { Component } from 'vue'
import App from '~/app.vue'
import UpdateNotice from '~/components/UpdateNotice.vue'
import NewConversation from '~/pages/index.vue'
import Setup from '~/pages/setup.vue'
import { useChatStore } from '~/stores/chat'
import { useConversationsStore } from '~/stores/conversations'
import { useSessionStore } from '~/stores/session'
import { ended, hubStandIn, json, page, refused } from '../hubStandIn'

const model = {
  url: 'http://model.invalid/v1',
  model: 'connect-a-model',
  profile: 'guided',
  context_tokens: 128000,
  max_output_tokens: 8000,
  timeout_seconds: 180,
  input_price: 1000000,
  output_price: 1000000,
  budget_micro: 20000000,
  turn_limit_micro: 2000000,
}
const mediaOff = { url: '', model: '', voice: '', price: 0, key_set: false }
const setup = {
  connected: false,
  revision: 0,
  live: true,
  unreadable: [] as string[],
  unknown_settings: [] as string[],
  model,
  key_set: true,
  budget_limit_micro: 50000000,
  chat: { kind: 'none', url: '', token_set: false },
  media_urls: ['https://api.openai.com/v1'],
  speech: mediaOff,
  transcription: mediaOff,
  chats: [] as { kind: string; url: string; token_set: boolean }[],
}
const agents = {
  model: 'connect-a-model',
  models: ['connect-a-model'],
  teams: [],
  autonomy: 'full',
}

const shellRoutes = {
  'GET /api/v1/agents': [json(agents)],
  'GET /api/v1/sessions': [page([])],
  'GET /api/v1/spend': [json({ company: false, teams: [], warnings: [] })],
  'GET /api/v1/wiki/settings': [
    json({
      installation: { enabled: false, may_change: false },
      personal: { enabled: false, may_change: false },
      teams: [],
    }),
  ],
}
const me = (id: string, formKey: string, access = { administrator: true, setup_available: true }) =>
  json({
    person: { id, name: id },
    form_key: formKey,
    version_available: false,
    ...access,
  })

function hubWithoutSetupOrVersion() {
  const hub = hubStandIn({
    ...shellRoutes,
    'GET /api/v1/me': [me('ada', 'key-1', { administrator: true, setup_available: false })],
  })
  // Observe requests before the stand-in can answer optional routes without recording them.
  const requested: string[] = []
  vi.stubGlobal('fetch', (input: RequestInfo | URL, init?: RequestInit) => {
    requested.push(new URL(input instanceof Request ? input.url : input, location.origin).pathname)
    return hub.fetch(input, init)
  })
  return requested
}

async function open(page: Component, routes: Parameters<typeof hubStandIn>[0], route?: string) {
  const hub = hubStandIn({
    'GET /api/v1/me': [me('ada', 'key-1')],
    'GET /api/v1/agents': [json(agents)],
    ...routes,
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  const mounted = await mountSuspended(page, route ? { route } : {})
  await flushPromises()
  return { hub, page: mounted }
}

afterEach(() => {
  clearNuxtState('setup')
  useSessionStore().$patch({
    status: 'unknown',
    person: null,
    pagesOf: null,
    administrator: false,
    setupAvailable: false,
    formKey: null,
    versionAvailable: false,
  })
  useChatStore().forget()
  useConversationsStore().forget()
  clearNuxtState(['spend', 'wiki', 'version'])
  vi.unstubAllGlobals()
})

describe('a hub without setup or version', () => {
  it.each(['/api/v1/setup', '/api/v1/version'])(
    'does not request %s when the administrator opens the start page',
    async (path) => {
      const requested = hubWithoutSetupOrVersion()
      const app = await mountSuspended(App, { route: '/' })
      onTestFinished(() => app.unmount())
      await vi.waitFor(() => {
        expect(app.find('nav a[href$="/people"]').exists()).toBe(true)
        expect(app.find('textarea').exists()).toBe(true)
      })
      await flushPromises()

      expect(requested).not.toContain(path)
    },
  )

  it('does not request setup when the administrator visits /setup directly', async () => {
    const requested = hubWithoutSetupOrVersion()
    const session = useSessionStore()
    await session.load()
    expect(session.administrator).toBe(true)
    const shown = await mountSuspended(Setup, { route: '/setup' })
    onTestFinished(() => shown.unmount())
    await flushPromises()

    expect(requested).not.toContain('/api/v1/setup')
  })

  it('checks for a release once the hub enables version, but only for an administrator', async () => {
    const me = (administrator: boolean, version_available: boolean) =>
      json({
        person: { id: 'ada', name: 'Ada' },
        form_key: 'key-1',
        administrator,
        version_available,
      })
    const hub = hubStandIn({
      'GET /api/v1/me': [me(true, false), me(true, true), me(false, true)],
      'GET /api/v1/version': [json({ installed: '1.0.0', latest: '1.1.0' })],
    })
    vi.stubGlobal('fetch', hub.fetch)
    const session = useSessionStore()
    await session.load()
    const notice = await mountSuspended(UpdateNotice)
    onTestFinished(() => notice.unmount())
    await flushPromises()

    expect(hub.to('GET', '/api/v1/version')).toHaveLength(0)
    await session.load()
    await flushPromises()
    expect(notice.text()).toContain('Kumonren 1.1.0 is out')
    expect(hub.to('GET', '/api/v1/version')).toHaveLength(1)
    await session.load()
    await flushPromises()
    expect(notice.find('[role="status"]').exists()).toBe(false)
    expect(hub.to('GET', '/api/v1/version')).toHaveLength(1)
  })
})

describe('setup across sign-in', () => {
  it.each(['ada', 'bob'])('keeps setup edits only for their author when %s returns', async (id) => {
    const configured = {
      ...setup,
      connected: true,
      chats: [{ kind: 'mattermost', url: 'https://chat.example', token_set: true }],
    }
    const next = {
      ...configured,
      model: { ...model, model: 'other-model' },
      chats: [{ ...configured.chats[0], url: 'https://other-chat.example' }],
    }
    const refreshed = Promise.withResolvers<Response>()
    let setupReply: Response | Promise<Response> = json(configured)()
    // Each parallel reader gets a fresh response body, including while re-entry is pending.
    const hub = hubStandIn({
      ...shellRoutes,
      'GET /api/v1/me': [me('ada', 'key-1'), refused('unauthorized', 401), me(id, 'key-2')],
      'GET /api/v1/sign-in': [json({ kind: 'token' })],
      'POST /api/v1/browser-session': [ended],
      'GET /api/v1/setup': [async () => (await setupReply).clone()],
    })
    vi.stubGlobal('fetch', hub.fetch)
    const app = await mountSuspended(App, { route: '/setup', attachTo: document.body })
    onTestFinished(() => app.unmount())
    const input = (name: string) => app.get<HTMLInputElement>(`input[name="${name}"]`)
    const modelForm = 'form[data-test="model"]'
    const session = useSessionStore()
    await vi.waitFor(() => expect(app.find(modelForm).exists()).toBe(true))
    await input('model').setValue('unsaved-model')
    await input('chat-url').setValue('https://draft-chat.example')
    await input('key').setValue('unsaved-provider-key')
    await input('token').setValue('unsaved-chat-token')
    const reads = hub.to('GET', '/api/v1/setup').length

    await session.load()
    await flushPromises()
    expect(app.get('input[autocomplete="current-password"]').isVisible()).toBe(true)
    const signedOutForm = app.find(modelForm)
    expect(signedOutForm.exists() && signedOutForm.isVisible()).toBe(false)
    expect(hub.to('GET', '/api/v1/setup')).toHaveLength(reads)

    setupReply = refreshed.promise
    await session.signIn('hub-token')
    await flushPromises()
    if (id !== 'ada') {
      expect(app.find(modelForm).exists()).toBe(false)
      expect(app.find('form[data-test="chat"]').exists()).toBe(false)
    }
    refreshed.resolve(json(id === 'ada' ? configured : next)())
    await flushPromises()

    expect(input('model').element.value).toBe(id === 'ada' ? 'unsaved-model' : 'other-model')
    expect(input('chat-url').element.value).toBe(
      id === 'ada' ? 'https://draft-chat.example' : 'https://other-chat.example',
    )
    expect(input('key').element.value).toBe(id === 'ada' ? 'unsaved-provider-key' : '')
    expect(input('token').element.value).toBe(id === 'ada' ? 'unsaved-chat-token' : '')
  })

  const nonAdmin = { administrator: false, setup_available: true }
  const lostAccess = [nonAdmin, { administrator: true, setup_available: false }]

  async function openSetup(access: typeof nonAdmin, routes: Parameters<typeof hubStandIn>[0]) {
    const users = [me('ada', 'key-1'), me('ada', 'key-1', access), me('ada', 'key-1')]
    const { hub, page: shown } = await open(Setup, { 'GET /api/v1/me': users, ...routes }, '/setup')
    onTestFinished(() => shown.unmount())
    return { hub, shown, session: useSessionStore() }
  }

  it.each(lostAccess)('discards a setup reply from before access was lost (%j)', async (access) => {
    const stale = Promise.withResolvers<Response>()
    const { hub, shown, session } = await openSetup(access, {
      'GET /api/v1/setup': [() => stale.promise, json({ ...setup, connected: true })],
    })
    expect(hub.to('GET', '/api/v1/setup')).toHaveLength(1)

    await session.load()
    await flushPromises()
    expect(hub.to('GET', '/api/v1/setup')).toHaveLength(1)
    expect(shown.find('input[name="model"]').exists()).toBe(false)

    await session.load()
    await flushPromises()
    expect(shown.get<HTMLInputElement>('input[name="model"]').element.value).toBe(model.model)
    stale.resolve(refused('not_available', 404)())
    await flushPromises()
    expect(shown.get<HTMLInputElement>('input[name="model"]').element.value).toBe(model.model)
  })

  it('does not apply a pending restart reply after setup access is lost', async () => {
    const stale = Promise.withResolvers<Response>()
    const current = { ...setup, connected: true }
    const { hub, shown, session } = await openSetup(nonAdmin, {
      'GET /api/v1/setup': [json(current), () => stale.promise, json(current)],
      'PUT /api/v1/setup/model': [json({ revision: 1 }, 202)],
    })
    await shown.get('form[data-test="model"]').trigger('submit')
    await vi.waitFor(() => expect(hub.to('GET', '/api/v1/setup')).toHaveLength(2), 2000)

    await session.load()
    await session.load()
    await flushPromises()
    expect(shown.get<HTMLInputElement>('input[name="model"]').element.value).toBe(model.model)

    stale.resolve(json({ ...current, revision: 1, model: { ...model, model: 'stale-model' } })())
    await flushPromises()
    expect(shown.get<HTMLInputElement>('input[name="model"]').element.value).toBe(model.model)
    expect(shown.text()).not.toContain('The new settings are in effect')
  })
})

describe('connecting a model', () => {
  it('keeps a new conversation from the stand-in and links to the setup', async () => {
    const { page } = await open(NewConversation, { 'GET /api/v1/setup': [json(setup)] })
    expect(page.text()).toContain('Connect a model')
    expect(page.find('a[href$="/setup"]').exists()).toBe(true)
    expect(page.find('textarea').exists()).toBe(false)
  })

  it('names the stored secrets that have to be entered again', async () => {
    const unreadable = ['KUMONREN_MODEL_KEY', 'KUMONREN_TELEGRAM_TOKEN']
    const { page } = await open(Setup, {
      'GET /api/v1/setup': [json({ ...setup, unreadable })],
    })
    expect(page.get('[role="alert"]').text()).toContain(unreadable.join(', '))
    expect(page.find('input[name="key"]').exists()).toBe(true)
  })

  it('names the settings that nothing reads', async () => {
    const without = await open(Setup, { 'GET /api/v1/setup': [json(setup)] })
    expect(without.page.text()).not.toContain('typing mistakes')
    const { page } = await open(Setup, {
      'GET /api/v1/setup': [json({ ...setup, unknown_settings: ['KUMONREN_AUTONOMI'] })],
    })
    expect(page.text()).toContain('KUMONREN_AUTONOMI. Look for typing mistakes')
  })

  it('checks a candidate and says plainly why it did not answer', async () => {
    const { page, hub } = await open(Setup, {
      'GET /api/v1/setup': [json(setup)],
      'POST /api/v1/setup/check': [json({ ok: false, category: 'unauthorized' })],
    })
    await page.get('input[name="url"]').setValue('https://api.openai.com/v1')
    await page.get('input[name="model"]').setValue('gpt')
    await page.get('input[name="key"]').setValue('sk-1')
    // A price of another model is typed, never guessed.
    const check = () => page.get<HTMLButtonElement>('button[data-test="check"]').element
    expect(check().disabled).toBe(true)
    await page.get('input[name="input_price"]').setValue('1')
    await page.get('input[name="output_price"]').setValue('2.5')
    expect(page.get('input[name="key"]').attributes('type')).toBe('password')
    await page.get('button[data-test="check"]').trigger('click')
    await flushPromises()
    expect(page.text()).toContain('The provider refused the key')
    expect(hub.to('POST', '/api/v1/setup/check')[0]!.body).toMatchObject({
      url: 'https://api.openai.com/v1',
      model: 'gpt',
      key: 'sk-1',
      input_price: 1000000,
      output_price: 2500000,
    })
  })

  it('shows the budget that the settings of the installation allow', async () => {
    const { page } = await open(Setup, { 'GET /api/v1/setup': [json(setup)] })
    const budget = page.get('input[name="budget_micro"]')
    expect((budget.element as HTMLInputElement).value).toBe('20000000')
    const help = budget.attributes('aria-describedby')!.split(' ')
    expect(help.map((id) => page.find(`#${CSS.escape(id)}`).text()).join()).toContain('50000000')
  })

  it('saves and waits until the restarted hub runs the new settings', async () => {
    const live = { ...setup, connected: true, revision: 1, model: { ...model, model: 'gpt' } }
    const { page, hub } = await open(Setup, {
      'GET /api/v1/setup': [json(setup), json(live)],
      'PUT /api/v1/setup/model': [json({ revision: 1 }, 202)],
    })
    await page.get('input[name="url"]').setValue('https://api.openai.com/v1')
    await page.get('input[name="model"]').setValue('gpt')
    await page.get('input[name="key"]').setValue('sk-1')
    await page.get('input[name="input_price"]').setValue('0')
    await page.get('input[name="output_price"]').setValue('0')
    await page.get('form[data-test="model"]').trigger('submit')
    await vi.waitFor(() => expect(page.text()).toContain('The new settings are in effect'), 5000)
    expect(hub.to('PUT', '/api/v1/setup/model')).toHaveLength(1)
    expect((page.get('input[name="key"]').element as HTMLInputElement).value).toBe('')
  })
})

describe('replacing an unsupported chat', () => {
  const unsupported = { ...setup, chats: [{ kind: 'other', url: '', token_set: true }] }

  it('requires a choice before letting an administrator explicitly remove the chat', async () => {
    let current = unsupported
    const { page, hub } = await open(Setup, {
      'GET /api/v1/setup': [() => json(current)()],
      'PUT /api/v1/setup/chat': [
        () => {
          current = { ...setup, revision: 1 }
          return json({ revision: 1 }, 202)()
        },
      ],
    })
    const form = page.get('form[data-test="chat"]')
    const select = form.get('[role="combobox"]')
    const save = form.get<HTMLButtonElement>('button[type="submit"]')

    expect(select.text()).toBe('')
    expect(save.element.disabled).toBe(true)

    form.getComponent({ name: 'USelect' }).vm.$emit('update:modelValue', 'none')
    await nextTick()
    expect(select.text()).toContain('No chat')
    expect(save.element.disabled).toBe(false)
    await form.trigger('submit')
    await flushPromises()

    expect(hub.to('PUT', '/api/v1/setup/chat').map(({ body }) => body)).toEqual([{ kind: 'none' }])
    await vi.waitFor(() => expect(page.text()).toContain('The new settings are in effect'), 5000)
  })

  it('does not send a chat update on form submission without a choice', async () => {
    const { page, hub } = await open(Setup, {
      'GET /api/v1/setup': [json(unsupported)],
      'PUT /api/v1/setup/chat': [refused('invalid_chat', 400)],
    })
    await page.get('form[data-test="chat"]').trigger('submit')
    await flushPromises()

    expect(hub.to('PUT', '/api/v1/setup/chat')).toHaveLength(0)
  })
})
