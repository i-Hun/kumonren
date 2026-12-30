import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import { NuxtPage } from '#components'
import { useChatStore } from '~/stores/chat'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, noAnswer, refused } from '../hubStandIn'

const settings = {
  models: ['Swift', 'Atlas'],
  can_edit: true,
  purposes: [
    {
      purpose: 'chat',
      model: null,
      effective_model: null,
      source: 'none',
      chainable: true,
      backups: [],
    },
    {
      purpose: 'card',
      model: 'Atlas',
      effective_model: 'Atlas',
      source: 'card',
      chainable: true,
      backups: [],
    },
    {
      purpose: 'specialist',
      model: null,
      effective_model: 'Swift',
      source: 'subagent',
      chainable: false,
      backups: [],
    },
  ],
  operations: [
    {
      request_id: 'turn/1',
      purpose: 'chat',
      source: 'session',
      model: 'Atlas',
      actual_model: 'Spare',
      cost_micro: 123,
      held_micro: 50,
      skipped: [],
    },
    {
      request_id: 'turn/2',
      purpose: 'compaction',
      source: 'lead',
      model: 'Swift',
      actual_model: null,
      cost_micro: null,
      held_micro: 500,
      skipped: [],
    },
  ],
}
let page: VueWrapper

async function open(routes: Parameters<typeof hubStandIn>[0] = {}) {
  const hub = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'ada', name: 'Ada' }, form_key: 'key-1' })],
    'GET /api/v1/agents': [json({ teams: ['ops'], models: settings.models })],
    'GET /api/v1/model-purposes': [json(settings)],
    ...routes,
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  page = await mountSuspended(NuxtPage, { route: '/models' })
  await flushPromises()
  return hub
}

afterEach(() => {
  page?.unmount()
  useNuxtApp().$i18n.locale.value = 'en'
  useChatStore().forget()
  vi.unstubAllGlobals()
})

it('distinguishes inherited models, spare answers and unsettled requests', async () => {
  await open()
  expect(page.text()).toContain('Specialists')
  expect(page.text()).toContain('Atlas · Board setting')
  expect(page.text()).toContain('Swift · From subagents')
  const [answered, held] = page.findAll('ol[aria-label="Model requests"] > li')
  expect(answered!.text()).toContain('turn/1')
  expect(answered!.text()).toContain('Atlas')
  expect(answered!.text()).toContain('Actual model: Spare')
  expect(answered!.text()).toContain('$0.000123 + $0.00005 held')
  expect(held!.text()).toContain('Actual model: Not recorded')
  expect(held!.text()).toContain('Cost unknown')
  expect(held!.text()).toContain('$0.0005 held')
  expect(page.get('a[href="/app/board"]').text()).toContain('card')
})

it('shows the sole model without asking for a choice in each conversation', async () => {
  await open({
    'GET /api/v1/model-purposes': [
      json({
        ...settings,
        models: ['Swift'],
        purposes: [
          {
            purpose: 'chat',
            model: null,
            effective_model: 'Swift',
            source: 'operator',
            chainable: true,
            backups: [],
          },
        ],
      }),
    ],
  })
  expect(page.text()).toContain('Swift · From the operator')
  expect(page.text()).not.toContain('Choose a model before the first message')
  await page.get('[aria-label="Change New conversations"]').trigger('click')
  expect(page.get('[aria-label="New conversations"]').text()).toContain('No setting')
})

async function select(label: string, value: string | null) {
  page
    .findAllComponents({ name: 'USelect' })
    .find((one) => one.vm.$attrs['aria-label'] === label)!
    .vm.$emit('update:modelValue', value)
  await flushPromises()
}

async function save() {
  await page.get('form').trigger('submit')
  await flushPromises()
}

it('sets and turns off a personal advisor without backups', async () => {
  const path = '/api/v1/model-purposes'
  const advisor = {
    purpose: 'advisor',
    model: null,
    effective_model: null,
    source: 'none',
    chainable: false,
    backups: [],
  }
  const hub = await open({
    [`GET ${path}`]: [
      json({ ...settings, purposes: [advisor] }),
      json({
        ...settings,
        purposes: [{ ...advisor, model: 'Swift', effective_model: 'Swift', source: 'advisor' }],
      }),
      json({ ...settings, purposes: [advisor] }),
    ],
    [`POST ${path}`]: [json({ replayed: false }), json({ replayed: false })],
  })
  expect(page.text()).toContain('No backup model is used.')
  await page.get('[aria-label="Change Advisor"]').trigger('click')
  expect(page.get('[aria-label="Advisor"]').text()).toContain('Off')
  expect(page.find('form fieldset').exists()).toBe(false)
  await select('Advisor', 'Swift')
  await save()
  expect(page.text()).toContain('Swift · Set here')
  await page.get('[aria-label="Change Advisor"]').trigger('click')
  await select('Advisor', null)
  await save()
  expect(hub.to('POST', path).map(({ body }) => body)).toEqual([
    { purpose: 'advisor', model: 'Swift' },
    { purpose: 'advisor', model: null },
  ])
})

it('translates an open editor, request costs and a refusal without changing the selection', async () => {
  const path = '/api/v1/model-purposes'
  const hub = await open({ [`POST ${path}`]: [refused('invalid_purpose', 422)] })
  await page.get('[aria-label="Change New conversations"]').trigger('click')
  await select('New conversations', 'Swift')
  const { locale } = useNuxtApp().$i18n
  locale.value = 'ru'
  await flushPromises()
  expect(page.get('[aria-label="Чьи настройки"]').text()).toContain('Личные настройки')
  expect(page.get('[aria-label="Изменить: Новые чаты"]').attributes('aria-expanded')).toBe('true')
  expect(page.get('[aria-label="Новые чаты"]').text()).toContain('Swift')
  expect(page.text()).toContain('Swift · Из настроек субагентов')
  expect(page.text()).toContain('Сохранить настройку')
  const [first, second] = page.findAll('ol[aria-label="Запросы к моделям"] > li')
  for (const part of ['turn/1', 'Ответила модель: Spare', 'Выбрана: Atlas', '0,000123', '0,00005'])
    expect(first!.text()).toContain(part)
  for (const part of ['turn/2', 'Стоимость неизвестна', '0,0005', 'в резерве'])
    expect(second!.text()).toContain(part)
  expect(hub.to('GET', path)).toHaveLength(1)
  await save()
  expect(hub.to('POST', path)[0]!.body).toEqual({ purpose: 'chat', model: 'Swift' })
  expect(page.get('[role="alert"]').text()).toContain('Выберите назначение модели из списка.')
  locale.value = 'en'
  await flushPromises()
  expect(page.get('[role="alert"]').text()).toContain('Choose a model purpose from the list.')
  expect(page.get('[aria-label="New conversations"]').text()).toContain('Swift')
  expect(hub.to('POST', path)).toHaveLength(1)
  expect(hub.to('GET', path)).toHaveLength(2)
})

it('translates a failed team read and a retired model without losing the team', async () => {
  const path = '/api/v1/teams/ops/model-purposes'
  const hub = await open({
    [`GET ${path}`]: [noAnswer, json({ ...settings, models: ['Swift'], can_edit: false })],
  })
  await select('Whose settings', 'ops')
  expect(page.get('[role="alert"]').text()).toContain('No answer from the hub')
  useNuxtApp().$i18n.locale.value = 'ru'
  await flushPromises()
  expect(page.get('[role="alert"]').text()).toContain('Нет ответа от хаба')
  expect(page.get('[aria-label="Чьи настройки"]').text()).toContain('Команда ops')
  await page.get('[role="alert"] button').trigger('click')
  await flushPromises()
  expect(hub.to('GET', path)).toHaveLength(2)
  expect(page.text()).toContain('Эта модель больше недоступна')
  expect(page.text()).toContain('Только руководитель команды')
  expect(page.text()).not.toContain('turn/1')
  expect(page.find('[aria-expanded][aria-label="Изменить: Новые чаты"]').exists()).toBe(false)
})

it('keeps the personal choice and key over a lost reply, then reads the confirmed model', async () => {
  const path = '/api/v1/model-purposes'
  const hub = await open({
    [`GET ${path}`]: [
      json(settings),
      json(settings),
      json({
        ...settings,
        purposes: [
          {
            purpose: 'chat',
            model: 'Swift',
            effective_model: 'Swift',
            source: 'chat',
            chainable: true,
            backups: [],
          },
        ],
      }),
    ],
    [`POST ${path}`]: [noAnswer, json({ replayed: true })],
  })
  await page.get('[aria-label="Change New conversations"]').trigger('click')
  await select('New conversations', 'Swift')
  await save()
  expect(page.get('[role="alert"]').text()).toContain('Try again')
  expect(page.text()).not.toContain('Swift · Set here')
  await save()
  const [first, retry] = hub.to('POST', path)
  expect(first!.body).toEqual({ purpose: 'chat', model: 'Swift' })
  expect(first!.headers.get('x-form-key')).toBe('key-1')
  const key = first!.headers.get('idempotency-key')
  expect(key).toBeTruthy()
  expect(retry!.headers.get('idempotency-key')).toBe(key)
  expect(page.text()).toContain('Swift · Set here')
  expect(page.find('form').exists()).toBe(false)
})

it('uses the team board setting for cards, not the purpose endpoint', async () => {
  const path = '/api/v1/teams/ops/board/model'
  const hub = await open({
    'GET /api/v1/teams/ops/model-purposes': [json(settings)],
    [`POST ${path}`]: [json({ replayed: false })],
  })
  await select('Whose settings', 'ops')
  expect(page.get('a[href="/app/teams/ops/board"]').text()).toContain('card')
  await page.get('[aria-label="Change Board cards"]').trigger('click')
  await select('Board cards', null)
  await save()
  const changes = hub.asked.filter((request) => request.method === 'POST')
  expect(changes).toHaveLength(1)
  expect(changes[0]).toMatchObject({ path, body: { model: null } })
  expect(changes[0]!.headers.get('idempotency-key')).toBeTruthy()
})

it('drops the personal editor and requests when switching to a read-only team', async () => {
  await open({
    'GET /api/v1/teams/ops/model-purposes': [
      json({ ...settings, can_edit: false, operations: [] }),
    ],
  })
  await page.get('[aria-label="Change Specialists"]').trigger('click')
  await select('Specialists', 'Atlas')
  await select('Whose settings', 'ops')
  expect(page.find('form').exists()).toBe(false)
  expect(page.find('[aria-label="Change Specialists"]').exists()).toBe(false)
  expect(page.text()).not.toContain('turn/1')
  expect(page.text()).toContain('Only the team lead')
  expect(page.text()).not.toContain('No requests recorded.')
  expect(page.text()).toContain('Swift · From subagents')
})

it('reorders backups with buttons, saves the order and reads it back', async () => {
  const path = '/api/v1/model-purposes'
  const chat = (backups: string[]) => ({
    ...settings,
    models: ['Swift', 'Atlas', 'Nova'],
    purposes: [
      {
        purpose: 'chat',
        model: 'Swift',
        effective_model: 'Swift',
        source: 'chat',
        chainable: true,
        backups,
      },
    ],
    operations: [
      {
        ...settings.operations[0],
        skipped: [{ model: 'Swift', reason: 'quota', until: '2030-01-02T03:04:05.000Z' }],
      },
    ],
  })
  const hub = await open({
    [`GET ${path}`]: [json(chat(['Atlas', 'Nova'])), json(chat(['Nova', 'Atlas']))],
    [`POST ${path}`]: [json({ replayed: false })],
  })
  expect(page.text()).toContain('Backups: Atlas → Nova')
  expect(page.text()).toContain('Skipped Swift: its quota or rate limit was reached')
  expect(page.text()).toContain('available again after')
  await page.get('[aria-label="Change New conversations"]').trigger('click')
  await page.get('[aria-label="Move Nova up"]').trigger('click')
  await save()
  expect(hub.to('POST', path)[0]!.body).toEqual({
    purpose: 'chat',
    model: 'Swift',
    backups: ['Nova', 'Atlas'],
  })
  expect(page.text()).toContain('Backups: Nova → Atlas')
})
