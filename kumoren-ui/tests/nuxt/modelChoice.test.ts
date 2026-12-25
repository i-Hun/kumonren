import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import ConversationView from '~/components/ConversationView.vue'
import NewConversation from '~/pages/index.vue'
import { useChatStore } from '~/stores/chat'
import { conversation, done, hubStandIn, json, noAnswer, refused, turn } from '../hubStandIn'

const catalogue = (models: string[]) =>
  json({
    model: 'operator',
    models,
    profile: 'guided',
    teams: ['ops'],
    mattermost: false,
    company_sign_in: false,
  })

afterEach(() => {
  useChatStore().forget()
  vi.unstubAllGlobals()
})

it.each([null, 'ops'])(
  'requires a choice before sending to %s and keeps it for a retry',
  async (team) => {
    const chat = useChatStore()
    chat.nextTeam = team
    const path = `/api/v1${team ? `/teams/${team}` : ''}/sessions/${chat.nextName}/messages`
    const hub = hubStandIn({
      'GET /api/v1/agents': [catalogue(['operator', 'small'])],
      [`POST ${path}`]: [noAnswer],
    })
    vi.stubGlobal('fetch', hub.fetch)
    const page = await mountSuspended(NewConversation)
    await flushPromises()
    await page.get('textarea').setValue('Hello')
    expect(page.get('button[aria-label="Send"]').attributes('disabled')).toBeDefined()
    await page.get('form').trigger('submit')
    await flushPromises()
    expect(hub.to('POST', path)).toHaveLength(0)
    expect(page.get('[role="combobox"][aria-label="Model"]').text()).toContain('Choose a model')
    expect(page.text()).not.toContain('operator')
    const select = page
      .findAllComponents({ name: 'USelect' })
      .find((item) => item.vm.$attrs['aria-label'] === 'Model')!
    select.vm.$emit('update:modelValue', 'small')
    await flushPromises()
    await page.get('form').trigger('submit')
    await flushPromises()
    page.unmount()

    const again = await mountSuspended(NewConversation)
    await flushPromises()
    expect(again.get('[aria-label="Model"]').text()).toContain('small')
    await again.get('button[aria-label="Send"]').trigger('click')
    await flushPromises()
    const sent = hub.to('POST', path)
    expect(sent.map(({ body }) => body)).toEqual(Array(2).fill({ text: 'Hello', model: 'small' }))
    expect(sent[1]!.headers.get('idempotency-key')).toBe(sent[0]!.headers.get('idempotency-key'))
    again.unmount()
  },
)

it('can read the catalogue again without sending the draft on a guess', async () => {
  const hub = hubStandIn({
    'GET /api/v1/agents': [noAnswer, catalogue(['operator', 'small'])],
  })
  vi.stubGlobal('fetch', hub.fetch)
  const page = await mountSuspended(NewConversation)
  await flushPromises()
  await page.get('textarea').setValue('Hello')
  await page.get('form').trigger('submit')
  await flushPromises()
  expect(hub.asked.some(({ method }) => method === 'POST')).toBe(false)
  expect(page.get('[role="alert"]').text()).toContain('Could not load the models')
  await page.get('[role="alert"] button').trigger('click')
  await flushPromises()
  expect(page.get('textarea').element.value).toBe('Hello')
  expect(page.get('[aria-label="Model"]').text()).toContain('Choose a model')
  expect(page.find('[role="alert"]').exists()).toBe(false)
  page.unmount()
})

it('keeps the draft and requires another choice if the only model was replaced', async () => {
  const chat = useChatStore()
  const path = `/api/v1/sessions/${chat.nextName}/messages`
  const hub = hubStandIn({
    'GET /api/v1/agents': [catalogue(['operator']), catalogue(['new'])],
    [`POST ${path}`]: [refused('model_unavailable', 409), noAnswer],
  })
  vi.stubGlobal('fetch', hub.fetch)
  const page = await mountSuspended(NewConversation)
  await flushPromises()
  await page.get('textarea').setValue('Keep these words')
  await page.get('form').trigger('submit')
  await flushPromises()
  expect(page.get('[role="alert"]').text()).toContain('Choose another model')
  expect(page.get('textarea').element.value).toBe('Keep these words')
  expect(page.get('button[aria-label="Send"]').attributes('disabled')).toBeDefined()
  await page.get('form').trigger('submit')
  await flushPromises()
  expect(hub.to('POST', path)).toHaveLength(1)

  const select = page
    .findAllComponents({ name: 'USelect' })
    .find((item) => item.vm.$attrs['aria-label'] === 'Model')!
  select.vm.$emit('update:modelValue', 'new')
  await flushPromises()
  await page.get('form').trigger('submit')
  await flushPromises()
  const sent = hub.to('POST', path)
  expect(sent.map(({ body }) => body)).toEqual([
    { text: 'Keep these words', model: 'operator' },
    { text: 'Keep these words', model: 'new' },
  ])
  expect(sent[1]!.headers.get('idempotency-key')).not.toBe(sent[0]!.headers.get('idempotency-key'))
  page.unmount()
})

it('uses the operator choice for conversations that predate model selection, not for empty ones', async () => {
  const old = { ...conversation(done('First', { models: ['historical'] })), model: null }
  const hub = hubStandIn({
    'GET /api/v1/agents': [catalogue(['operator', 'small'])],
    'GET /api/v1/sessions/one': [json(old)],
    'POST /api/v1/sessions/one/messages': [noAnswer],
    'GET /api/v1/sessions/upload': [json({ ...conversation(), session_id: 'upload' })],
  })
  vi.stubGlobal('fetch', hub.fetch)
  const open = (name: string) =>
    mountSuspended(ConversationView, { props: { address: { team: null, name } } })
  const page = await open('one')
  await flushPromises()
  expect(page.find('[aria-label="Model"]').exists()).toBe(false)
  expect(page.get('footer').text()).toContain('operator')
  expect(page.get('summary').text()).toContain('Model: historical')
  await page.get('textarea').setValue('Follow-up')
  await page.get('form').trigger('submit')
  await flushPromises()
  expect(hub.to('POST', '/api/v1/sessions/one/messages')[0]?.body).toEqual({
    text: 'Follow-up',
    model: 'operator',
  })
  page.unmount()

  const empty = await open('upload')
  await flushPromises()
  expect(empty.get('[aria-label="Model"]').text()).toContain('Choose a model')
  await empty.get('textarea').setValue('First message')
  expect(empty.get('button[aria-label="Send"]').attributes('disabled')).toBeDefined()
  empty.unmount()
})

it('shows the recorded model and exact cost with each answer after removal', async () => {
  const record = conversation(
    done('First', { models: ['earlier'], cost: { settled_micro: 101, held_micro: 0 } }),
    done('Second', { models: ['retired'], cost: { settled_micro: 1999, held_micro: 0 } }),
    turn({ state: 'failed', code: 'model_unavailable' }),
  )
  const hub = hubStandIn({
    'GET /api/v1/agents': [catalogue(['operator', 'small'])],
    'GET /api/v1/teams/ops/sessions/one': [json({ ...record, model: 'retired' })],
  })
  vi.stubGlobal('fetch', hub.fetch)
  const page = await mountSuspended(ConversationView, {
    props: { address: { team: 'ops', name: 'one' } },
  })
  await flushPromises()
  const [first, second] = page.findAll('details > summary')
  expect(first!.text()).toContain('Model: earlier')
  expect(first!.text()).toContain('$0.000101')
  expect(second!.text()).toContain('Model: retired')
  expect(second!.text()).toContain('$0.001999')
  expect(page.get('footer').text()).toContain('retired')
  expect(page.get('footer').text()).toContain('$0.0021')
  expect(page.find('[aria-label="Model"]').exists()).toBe(false)
  expect(page.text()).not.toContain('operator')
  expect(page.get('[role="region"]').text()).toContain('no longer available')
  expect(page.text()).toContain('Start a new conversation')
  page.unmount()
})
