import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, describe, expect, it, onTestFinished, vi } from 'vitest'
import { useHub } from '~/composables/useHub'
import Setup from '~/pages/setup.vue'
import { useSessionStore } from '~/stores/session'
import { ended, hubStandIn, json, refused } from '../hubStandIn'

const model = {
  url: 'https://model.example/v1',
  model: 'current-model',
  profile: 'guided',
  context_tokens: 128000,
  max_output_tokens: 8000,
  timeout_seconds: 180,
  input_price: 1000000,
  output_price: 1000000,
  budget_micro: 20000000,
  turn_limit_micro: 2000000,
}
const setup = {
  connected: true,
  revision: 0,
  live: true,
  unreadable: [],
  model,
  key_set: true,
  budget_limit_micro: 50000000,
  chat: { kind: 'mattermost', url: 'https://chat.example', token_set: true },
  media_urls: ['https://api.openai.com/v1'],
  speech: { url: '', model: '', voice: '', price: 0, key_set: false },
  transcription: { url: '', model: '', voice: '', price: 0, key_set: false },
  chats: [{ kind: 'mattermost', url: 'https://chat.example', token_set: true }],
}

it.each([
  { limit: 2000000, typed: '', body: { turn_limit_micro: null } },
  { limit: 2000000, typed: '1500000', body: { turn_limit_micro: 1500000 } },
  // Not sent, so what is stored stays.
  { limit: 2000000, typed: '2000000', body: {} },
  { limit: null, typed: '', body: {} },
])('shows a turn limit and sends a changed one: %j', async ({ limit, typed, body }) => {
  const hub = hubStandIn({
    'GET /api/v1/me': [me('key-1')],
    'GET /api/v1/setup': [json({ ...setup, model: { ...model, turn_limit_micro: limit } })],
    'PUT /api/v1/setup/model': [refused('invalid', 422)],
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  const page = await mountSuspended(Setup)
  onTestFinished(() => page.unmount())
  await flushPromises()

  const field = page.get<HTMLInputElement>('input[name="turn_limit_micro"]')
  expect(field.element.value).toBe(String(limit ?? ''))
  await field.setValue(typed)
  await page.get('form[data-test="model"]').trigger('submit')
  await flushPromises()
  const [sent] = hub.to('PUT', '/api/v1/setup/model')
  const { turn_limit_micro, budget_micro } = sent!.body as Record<string, unknown>
  expect(budget_micro).toBe(20000000)
  expect(turn_limit_micro).toBe(body.turn_limit_micro)
})

it('switches a speech provider without showing or reusing the previous key', async () => {
  const url = 'https://voice.example/v1'
  let current = {
    ...setup,
    media_urls: [...setup.media_urls, url],
    speech: { url: setup.media_urls[0]!, model: 'old', voice: 'default', price: 80, key_set: true },
  }
  const hub = hubStandIn({
    'GET /api/v1/me': [me('key-1')],
    'GET /api/v1/setup': [() => json(current)()],
    'PUT /api/v1/setup/media': [
      () => {
        current = { ...current, speech: { ...current.speech, url }, revision: 1 }
        return json({ revision: 1 }, 202)()
      },
    ],
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  const page = await mountSuspended(Setup)
  onTestFinished(() => page.unmount())
  await flushPromises()

  const form = page.get('form[data-test="speech"]')
  const key = form.get<HTMLInputElement>('input[type="password"]')
  const save = form.get<HTMLButtonElement>('button[type="submit"]')
  expect(key.element.value).toBe('')
  form.getComponent({ name: 'USelect' }).vm.$emit('update:modelValue', url)
  await nextTick()
  expect(save.element.disabled).toBe(true)
  await key.setValue('fresh-key')
  expect(save.element.disabled).toBe(false)
  await form.trigger('submit')
  await flushPromises()
  expect(hub.to('PUT', '/api/v1/setup/media').map(({ body }) => body)).toEqual([
    {
      service: 'speech',
      enabled: true,
      url,
      model: 'old',
      voice: 'default',
      price: 80,
      key: 'fresh-key',
    },
  ])
  await vi.waitFor(() => expect(page.text()).toContain('The new settings are in effect'), 5000)
  expect(page.get('form[data-test="speech"] input[type="password"]').element).toHaveProperty(
    'value',
    '',
  )
})

const drafts = {
  model: 'unsaved-model',
  key: 'unsaved-provider-key',
  'chat-url': 'https://draft-chat.example',
  token: 'unsaved-chat-token',
  input_price: '1',
  output_price: '2',
}
const me = (form_key: string) =>
  json({ person: { id: 'ada', name: 'Ada' }, form_key, administrator: true, setup_available: true })
const accepted = json({ revision: 1 }, 202)
const operations = [
  {
    name: 'model Check',
    form: 'model',
    button: 'button[data-test="check"]',
    method: 'POST',
    path: '/api/v1/setup/check',
    success: json({ ok: true }),
  },
  {
    name: 'model Save',
    form: 'model',
    button: 'button[type="submit"]',
    method: 'PUT',
    path: '/api/v1/setup/model',
    success: accepted,
  },
  {
    name: 'chat Save',
    form: 'chat',
    button: 'button[type="submit"]',
    method: 'PUT',
    path: '/api/v1/setup/chat',
    success: accepted,
  },
]

afterEach(() => {
  vi.useRealTimers()
  vi.unstubAllGlobals()
  clearNuxtState('setup')
  useSessionStore().$patch({
    status: 'unknown',
    person: null,
    pagesOf: null,
    administrator: false,
    setupAvailable: false,
    formKey: null,
  })
})

type Routes = Parameters<typeof hubStandIn>[0]

async function open(
  action: (typeof operations)[number],
  answers: Routes[string],
  routes: Routes = {},
) {
  const hub = hubStandIn({
    'GET /api/v1/me': [me('first-key'), refused('unauthorized', 401), me('second-key')],
    'GET /api/v1/sign-in': [json({ kind: 'token' })],
    'POST /api/v1/browser-session': [ended],
    'GET /api/v1/setup': [json(setup), json(setup), json({ ...setup, revision: 1 })],
    'GET /api/v1/agents': [
      json({ model: model.model, models: [model.model], teams: [], autonomy: 'full' }),
    ],
    [`${action.method} ${action.path}`]: answers,
    ...routes,
  })
  vi.stubGlobal('fetch', hub.fetch)
  const session = useSessionStore()
  await session.load()
  const shown = await mountSuspended(Setup, { route: '/setup' })
  onTestFinished(() => shown.unmount())
  await flushPromises()
  const input = (name: string) => shown.get<HTMLInputElement>(`input[name="${name}"]`)
  for (const [name, value] of Object.entries(drafts)) await input(name).setValue(value)
  const form = shown.get(`form[data-test="${action.form}"]`)
  const button = () => form.get<HTMLButtonElement>(action.button).element
  const dispatch = () => {
    // Hit the real handler, even if the form is retained out of sight or its button is disabled.
    if (action.method === 'POST') button().dispatchEvent(new MouseEvent('click', { bubbles: true }))
    else form.element.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }))
  }
  const currentDrafts = () =>
    Object.fromEntries(Object.keys(drafts).map((name) => [name, input(name).element.value]))
  return { hub, session, shown, button, dispatch, currentDrafts }
}

it('replaces an unfinished setup read after key renewal', async () => {
  const initial = Promise.withResolvers<Response>()
  const hub = hubStandIn({
    'GET /api/v1/me': [me('first-key'), me('second-key')],
    'GET /api/v1/setup': [() => initial.promise, json(setup)],
  })
  vi.stubGlobal('fetch', hub.fetch)
  const session = useSessionStore()
  await session.load()
  const shown = await mountSuspended(Setup, { route: '/setup' })
  onTestFinished(() => shown.unmount())
  await flushPromises()
  expect(hub.to('GET', '/api/v1/setup')).toHaveLength(1)

  await session.load()
  await flushPromises()
  expect(session.formKey).toBe('second-key')
  expect(hub.to('GET', '/api/v1/setup')).toHaveLength(2)
  const modelValue = () => shown.get<HTMLInputElement>('input[name="model"]').element.value
  expect(modelValue()).toBe(model.model)

  initial.resolve(json({ ...setup, model: { ...model, model: 'old-model' }, key_set: false })())
  await flushPromises()
  expect(modelValue()).toBe(model.model)
  // This help follows the live setup prop, unlike the input's editable draft.
  expect(shown.text()).toContain('Leave empty to keep the stored key.')
})

describe.each(operations)('setup access: $name', (action) => {
  it.each(['after expiry', 'as expiry interrupts dispatch'])(
    'does not send a request %s',
    async (timing) => {
      const ways = Promise.withResolvers<Response>()
      const { hub, session, dispatch, currentDrafts } = await open(
        action,
        [refused('invalid', 400)],
        {
          'GET /api/v1/sign-in': [() => ways.promise],
        },
      )
      if (timing === 'as expiry interrupts dispatch') dispatch()
      // Do not finish discovering the sign-in method yet: capability is gone but the forms remain.
      const expired = session.expired()
      await flushPromises()
      expect(session.setupAvailable).toBe(false)
      expect(session.status).toBe('in')
      if (timing === 'after expiry') dispatch()
      await flushPromises()
      expect(currentDrafts()).toEqual(drafts)
      ways.resolve(json({ kind: 'token' })())
      await expired

      expect(hub.to(action.method, action.path)).toHaveLength(0)
      expect(hub.to('GET', '/api/v1/setup')).toHaveLength(1)
    },
  )

  it.each(['success', 'failure', 'unauthorized'])(
    'discards a deferred %s after the same administrator signs in again',
    async (reply) => {
      const pending = Promise.withResolvers<Response>()
      const { hub, session, shown, button, dispatch, currentDrafts } = await open(action, [
        () => pending.promise,
      ])
      dispatch()
      await flushPromises()
      expect(hub.to(action.method, action.path)).toHaveLength(1)
      await session.load() // GET /me now discovers the expired session.
      expect(session.status).toBe('out')
      await session.signIn('hub-token')
      await flushPromises()
      expect(session.formKey).toBe('second-key')
      expect(currentDrafts()).toEqual(drafts)
      const reads = hub.to('GET', '/api/v1/setup').length

      vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
      const result =
        reply === 'success'
          ? action.success
          : reply === 'unauthorized'
            ? refused('unauthorized', 401)
            : refused('invalid', 400)
      pending.resolve(result())
      await flushPromises()
      await vi.advanceTimersByTimeAsync(1000)
      await flushPromises()

      expect(session.status).toBe('in')
      expect(hub.to('GET', '/api/v1/setup')).toHaveLength(reads)
      expect(currentDrafts()).toEqual(drafts)
      expect(shown.find('[role="alert"]').exists()).toBe(false)
      expect(shown.text()).not.toContain('The model answered')
      expect(shown.text()).not.toContain('The new settings are in effect')
      expect(shown.text()).not.toContain('The hub is restarting')
      expect(button().disabled).toBe(false)
    },
  )

  it.each(['2xx', '401', '403'])('ignores late %s on key-only renewal', async (reply) => {
    const pending = Promise.withResolvers<Response>()
    const { hub, session, shown, button, dispatch, currentDrafts } = await open(
      action,
      [() => pending.promise, action.success],
      {
        'GET /api/v1/me': [me('first-key'), me('second-key')],
        'PUT /api/v1/sessions/one/title': [refused('invalid_form_key', 403)],
        'GET /api/v1/setup': [json(setup), json({ ...setup, revision: 1 })],
      },
    )

    dispatch()
    await flushPromises()
    expect(hub.to(action.method, action.path)).toHaveLength(1)
    // An ordinary mutation discovers another tab's session and reloads /me.
    await useHub().PUT('/api/v1/sessions/{name}/title', {
      params: { path: { name: 'one' } },
      body: { title: 'Renamed' },
    })
    expect(session.status).toBe('in')
    expect(session.formKey).toBe('second-key')
    expect(currentDrafts()).toEqual(drafts)

    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
    const result =
      reply === '2xx'
        ? action.success
        : reply === '401'
          ? refused('unauthorized', 401)
          : refused('invalid_form_key', 403)
    pending.resolve(result())
    await flushPromises()
    await vi.advanceTimersByTimeAsync(1000)
    await flushPromises()

    expect(session.status).toBe('in')
    expect(hub.to('GET', '/api/v1/sign-in')).toHaveLength(0)
    expect(hub.to('GET', '/api/v1/me')).toHaveLength(2)
    expect(hub.to('GET', '/api/v1/setup')).toHaveLength(1)
    expect(currentDrafts()).toEqual(drafts)
    expect(shown.find('[role="alert"]').exists()).toBe(false)
    expect(shown.text()).not.toContain('The model answered')
    expect(shown.text()).not.toContain('The new settings are in effect')
    expect(button().disabled).toBe(false)

    dispatch()
    await flushPromises()
    expect(
      hub.to(action.method, action.path).map(({ headers }) => headers.get('x-form-key')),
    ).toEqual(['first-key', 'second-key'])
    await vi.advanceTimersByTimeAsync(1000)
    await flushPromises()
    expect(shown.text()).toContain(
      action.method === 'POST' ? 'The model answered' : 'The new settings are in effect',
    )
  })
})
