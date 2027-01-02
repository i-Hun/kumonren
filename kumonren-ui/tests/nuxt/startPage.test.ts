import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import NewConversation from '~/pages/index.vue'
import { useChatStore } from '~/stores/chat'
import { useSessionStore } from '~/stores/session'
import { settings } from '../autonomyHub'
import { hubStandIn, json, noAnswer } from '../hubStandIn'

async function open(models: string[], routes: Parameters<typeof hubStandIn>[0] = {}) {
  const agents = { model: 'operator', models, profile: 'guided', teams: ['ops'], autonomy: 'full' }
  const hub = hubStandIn({ 'GET /api/v1/agents': [json(agents)], ...routes })
  vi.stubGlobal('fetch', hub.fetch)
  const page = await mountSuspended(NewConversation)
  await flushPromises()
  return { hub, page }
}

async function choose(page: VueWrapper, model: string) {
  page
    .findAllComponents({ name: 'USelect' })
    .find((item) => item.vm.$attrs['aria-label'] === 'Model')!
    .vm.$emit('update:modelValue', model)
  await flushPromises()
}

afterEach(() => {
  useNuxtApp().$i18n.locale.value = 'en'
  useChatStore().forget()
  vi.unstubAllGlobals()
})

describe('the start page', () => {
  it.each(['operator', 'alpha'])(
    'shows the hub preview %s and sends without an explicit model when chat is unset',
    async (preview) => {
      const path = `/api/v1/sessions/${useChatStore().nextName}/messages`
      const { page, hub } = await open(['operator', 'alpha'], {
        'GET /api/v1/model-purposes': [
          json({ purposes: [{ purpose: 'chat', model: null, effective_model: preview }] }),
        ],
        [`POST ${path}`]: [noAnswer],
      })
      await page.get('textarea').setValue('Hello')
      const send = page.get('button[aria-label="Send"]')
      expect(send.attributes('disabled')).toBeUndefined()
      expect(page.get('[aria-label="Model"]').text()).toContain(preview)
      await send.trigger('click')
      await flushPromises()
      expect(hub.to('POST', path).map(({ body }) => body)).toEqual([{ text: 'Hello' }])
      page.unmount()
    },
  )

  it.each([undefined, null, 'connect-a-model'])(
    'does not default to the setup placeholder with preview %s',
    async (preview) => {
      const { page } = await open(['connect-a-model'], {
        'GET /api/v1/model-purposes': [
          json({ purposes: [{ purpose: 'chat', model: null, effective_model: preview }] }),
        ],
      })
      await page.get('textarea').setValue('Hello')
      expect(page.get('button[aria-label="Send"]').attributes('disabled')).toBeDefined()
      page.unmount()
    },
  )

  it('waits for the team chat setting before using the only available model', async () => {
    const chat = useChatStore()
    const path = `/api/v1/teams/ops/sessions/${chat.nextName}/messages`
    const pending = Promise.withResolvers<Response>()
    const { page, hub } = await open(['operator'], {
      'GET /api/v1/teams/ops/model-purposes': [noAnswer, () => pending.promise],
      [`POST ${path}`]: [noAnswer],
    })
    chat.nextTeam = 'ops'
    await flushPromises()
    await page.get('textarea').setValue('Hello')
    expect(page.get('[role="alert"]').text()).toContain('Could not load the chat setting')
    useNuxtApp().$i18n.locale.value = 'ru'
    await flushPromises()
    expect(page.get('[role="alert"]').text()).toContain('Не удалось загрузить настройку чата')
    expect(page.get('[role="alert"]').text()).toContain('Нет ответа от хаба')
    expect(page.get('[role="alert"] button').text()).toBe('Обновить')
    expect(hub.to('GET', '/api/v1/teams/ops/model-purposes')).toHaveLength(1)
    useNuxtApp().$i18n.locale.value = 'en'
    await flushPromises()
    await page.get('form').trigger('submit')
    await flushPromises()
    expect(hub.to('POST', path)).toHaveLength(0)
    await page.get('[role="alert"] button').trigger('click')
    await flushPromises()
    expect(page.get('button[aria-label="Send"]').attributes('disabled')).toBeDefined()
    pending.resolve(
      json({
        purposes: [
          { purpose: 'chat', model: null, effective_model: 'operator', source: 'operator' },
        ],
      })(),
    )
    await flushPromises()
    expect(page.get('footer').text()).toContain('operator')
    expect(page.find('[aria-label="Model"]').exists()).toBe(false)
    await page.get('form').trigger('submit')
    await flushPromises()
    expect(hub.to('POST', path)[0]?.body).toEqual({ text: 'Hello' })
    page.unmount()
  })

  it('keeps a team preview on retry without overriding the hub’s choice', async () => {
    const chat = useChatStore()
    const path = `/api/v1/teams/ops/sessions/${chat.nextName}/messages`
    const setting = (model: string) => json({ purposes: [{ purpose: 'chat', model }] })
    const { page, hub } = await open(['operator', 'small'], {
      'GET /api/v1/model-purposes': [setting('operator')],
      'GET /api/v1/teams/ops/model-purposes': [setting('small'), setting('operator')],
      [`POST ${path}`]: [noAnswer],
    })
    expect(page.get('[aria-label="Model"]').text()).toContain('operator')
    chat.nextTeam = 'ops'
    await flushPromises()
    expect(page.get('[aria-label="Model"]').text()).toContain('small')
    await page.get('textarea').setValue('Hello')
    await page.get('form').trigger('submit')
    await flushPromises()
    page.unmount()

    const again = await mountSuspended(NewConversation)
    await flushPromises()
    expect(again.get('[aria-label="Model"]').text()).toContain('small')
    await again.get('form').trigger('submit')
    await flushPromises()
    const attempts = hub.to('POST', path)
    expect(attempts.map(({ body }) => body)).toEqual(Array(2).fill({ text: 'Hello' }))
    expect(attempts[1]!.headers.get('idempotency-key')).toBe(
      attempts[0]!.headers.get('idempotency-key'),
    )
    again.unmount()
  })

  it('does not replace an unavailable setting with an inherited or sole model', async () => {
    const { page } = await open(['operator'], {
      'GET /api/v1/model-purposes': [
        json({ purposes: [{ purpose: 'chat', model: 'retired', effective_model: 'operator' }] }),
      ],
    })
    await page.get('textarea').setValue('Keep this draft')
    expect(page.get('button[aria-label="Send"]').attributes('disabled')).toBeDefined()
    expect(page.get('[role="alert"]').text()).toContain('Choose another model')
    await choose(page, 'operator')
    expect(page.get('button[aria-label="Send"]').attributes('disabled')).toBeUndefined()
    page.unmount()
  })

  it.each([
    ['full', 'It sends and changes things through connected services without asking you first.'],
    [
      'reversible',
      'It asks you before anything that cannot be undone through a connected service, such as sending.',
    ],
    ['read', 'It asks you before it sends or changes anything through a connected service.'],
  ])('says when the agent of a team asks with autonomy %s', async (autonomy, said) => {
    const agents = { model: 'm-1', models: ['m-1'], teams: ['ops'], profile: 'guided', autonomy }
    useChatStore().nextTeam = 'ops'
    const standIn = hubStandIn({ 'GET /api/v1/agents': [json(agents)] })
    vi.stubGlobal('fetch', standIn.fetch)
    useSessionStore().$patch({ status: 'in', person: { id: 'local', name: 'Ada' } })
    const page = await mountSuspended(NewConversation)
    await vi.waitFor(() => expect(page.text()).toContain(said))
    page.unmount()
  })

  it('says what the agent of the person asks about under their own mode', async () => {
    const asks = settings('limited', { final: { locked: 'Set by your company' } }, [
      { tool: 'crm/find', value: 'ask' },
      { tool: 'crm/drop', value: 'agent' },
    ])
    const decides = settings('yolo')
    const { page } = await open(['m-1'], { 'GET /api/v1/autonomy': [asks, decides] })
    const text = () => page.get('h1 + p').text()
    // The level of this installation is full and asks about nothing.
    expect(text()).toContain(
      'Mode: Limited. The agent asks you about: Changes that cannot be undone;',
    )
    expect(text()).toContain('Messages and mail in your name')
    expect(text()).toContain('Work with cards; crm/find.')
    expect(text()).not.toContain('Changes that can be undone')
    expect(text()).not.toContain('crm/drop')
    expect(text()).not.toContain('without asking you first')
    useNuxtApp().$i18n.locale.value = 'ru'
    await flushPromises()
    expect(text()).toContain('Режим: Ограниченный. Агент спросит вас о следующем: ')
    page.unmount()

    useNuxtApp().$i18n.locale.value = 'en'
    const later = await mountSuspended(NewConversation)
    await flushPromises()
    expect(later.get('h1 + p').text()).toContain('Mode: Yolo. The agent decides by itself.')
    later.unmount()
  })

  it('does not guess when the settings of the person are not read', async () => {
    const { page } = await open(['m-1'], { 'GET /api/v1/autonomy': [noAnswer] })
    expect(page.get('h1 + p').text()).toContain('Autonomy not read')
    expect(page.text()).not.toContain('without asking you first')
    page.unmount()
  })
})
