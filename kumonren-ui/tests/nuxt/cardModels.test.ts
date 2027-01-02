import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import AgentStart from '~/components/AgentStart.vue'
import CardModelEditor from '~/components/CardModelEditor.vue'
import CardModelSelect from '~/components/CardModelSelect.vue'
import TaskAttempts from '~/components/TaskAttempts.vue'
import PersonalBoard from '~/pages/board/index.vue'
import TaskPage from '~/pages/teams/[team]/board/[task].vue'
import BoardPage from '~/pages/teams/[team]/board/index.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, refused } from '../hubStandIn'
import { boardPeople } from '../boardPeople'

const board = '/api/v1/teams/ops/board'
const task = {
  id: 't1',
  title: 'Check totals',
  body: '',
  status: 'ready',
  assignee: 'agent',
  assignment: 1,
  revision: 0,
  waits_for: [],
  model: null,
  model_source: null,
}
let page: VueWrapper

afterEach(() => {
  page?.unmount()
  vi.unstubAllGlobals()
})

function detail(model: string | null) {
  return json({
    task: { ...task, model, model_source: model && 'setting' },
    can_edit: false,
    plan: { mode: 'classic', start_at: null, start_note: null },
    cycles: [],
    attempts: [],
    comments: [],
  })
}

async function open(list: boolean, routes: Parameters<typeof hubStandIn>[0] = {}) {
  const hub = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1' })],
    [`GET ${board}`]: [json({ tasks: [] })],
    [`GET ${board}/model`]: [json({ model: null, models: ['Swift'], can_edit: true })],
    [`GET ${board}/t1`]: [detail(null)],
    [`POST ${board}`]: [refused('try_again', 503), json({ task, replayed: true })],
    ...routes,
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  page = list
    ? await mountSuspended(BoardPage, { route: '/teams/ops/board?view=table' })
    : await mountSuspended(TaskPage, { route: '/teams/ops/board/t1' })
  await flushPromises()
  return hub
}

it('keeps the model when retrying creation, not when adding the next task', async () => {
  const hub = await open(true)
  const selector = () => page.getComponent(CardModelSelect)
  await page.get('[aria-label="Title"]').setValue(task.title)
  selector().vm.$emit('update:modelValue', 'Swift')
  await page.get('form').trigger('submit')
  await flushPromises()
  expect(hub.to('POST', board)[0]!.body).toMatchObject({ model: 'Swift' })
  expect(selector().props('modelValue')).toBe('Swift')
  await page.get('form').trigger('submit')
  await flushPromises()
  const [first, second] = hub.to('POST', board)
  expect(second!.headers.get('idempotency-key')).toBe(first!.headers.get('idempotency-key'))
  expect(selector().props('modelValue')).toBeNull()
})

it('keeps the draft, chosen model and localized refusal when switching languages', async () => {
  const hub = await open(true, { [`POST ${board}`]: [refused('invalid_model', 422)] })
  await page.get('[aria-label="Title"]').setValue(task.title)
  page.getComponent(CardModelSelect).vm.$emit('update:modelValue', 'Swift')
  await page.get('form').trigger('submit')
  await flushPromises()
  expect(page.text()).toContain('This model is not available. Choose a model from the list.')
  const { locale } = useNuxtApp().$i18n
  const previous = locale.value
  try {
    locale.value = 'ru'
    await flushPromises()
    expect(page.text()).toContain('Эта модель недоступна. Выберите модель из списка.')
    expect(page.text()).toContain('Доска команды ops')
    expect(page.get<HTMLInputElement>('[aria-label="Название"]').element.value).toBe(task.title)
    expect(page.getComponent(CardModelSelect).props('label')).toBe('Модель карточки')
    expect(page.getComponent(CardModelSelect).props('inherit')).toBe('Выбрать позже')
    expect(page.getComponent(CardModelSelect).props('modelValue')).toBe('Swift')
    expect(hub.to('GET', `${board}/model`)).toHaveLength(2)
    expect(hub.to('POST', board)).toHaveLength(1)
  } finally {
    locale.value = previous
  }
})

it('explains a blocked start without asking for consent or enabling the action', async () => {
  page = await mountSuspended(AgentStart, {
    props: {
      task: {
        ...task,
        status: 'ready',
        block: null,
        review_required: false,
        comment_count: 0,
        priority: 'normal',
      },
      problem: 'Swift',
    },
  })
  expect(page.text()).toContain('Swift Open the card to change its model.')
  expect(page.text()).not.toContain('Start it now?')
  const { locale } = useNuxtApp().$i18n
  const previous = locale.value
  try {
    locale.value = 'ru'
    await flushPromises()
    expect(page.text()).toContain('Swift Откройте карточку, чтобы изменить модель.')
    expect(page.text()).not.toContain('Запустить сейчас?')
    expect(page.get('button').attributes('disabled')).toBeDefined()
    await page
      .findAll('button')
      .find((button) => button.text() === 'Отмена')!
      .trigger('click')
    expect(page.emitted('cancel')).toHaveLength(1)
    expect(page.emitted('confirm')).toBeUndefined()
  } finally {
    locale.value = previous
  }
})

const start = () => page.findAll('button').find((button) => button.text() === 'Start')!

it('asks before starting a card even if there is only one available model', async () => {
  const hub = await open(false)
  expect(start().attributes('disabled')).toBeDefined()
  expect(page.text()).toContain('Choose a model before the agent can start.')
  expect(hub.to('POST', `${board}/t1/actions`)).toEqual([])
})

it.each(['Start', 'Schedule'])(
  'shows the effective model at %s and drops consent if a setting changes',
  async (action) => {
    let model = 'Swift'
    const hub = await open(false, {
      [`GET ${board}/model`]: [json({ model, models: ['Swift', 'Atlas'], can_edit: false })],
      [`GET ${board}/t1`]: [() => detail(model)()],
    })
    const ask = async () => {
      if (action === 'Schedule') {
        const input = page.get('[aria-label="Start at"]')
        await input.setValue('2028-01-02T10:30')
        await page
          .findAll('form')
          .find((form) => form.text().includes('Schedule'))!
          .trigger('submit')
      } else {
        await start().trigger('click')
      }
      return page.getComponent(AgentStart)
    }
    expect((await ask()).text()).toContain('Swift · from setting')
    model = 'Atlas'
    document.dispatchEvent(new Event('visibilitychange'))
    await vi.waitFor(() => expect(page.text()).toContain('Atlas · from setting'))
    expect(page.findComponent(AgentStart).exists()).toBe(false)
    expect(hub.to('POST', `${board}/t1/actions`)).toEqual([])
    expect((await ask()).text()).toContain('Atlas · from setting')
  },
)

it('discards the start prompt and the old board setting when the model was cleared', async () => {
  let cleared = false
  const actions = `${board}/t1/actions`
  const hub = await open(false, {
    [`GET ${board}/model`]: [
      () => json({ model: cleared ? null : 'Swift', models: ['Swift'], can_edit: false })(),
    ],
    [`GET ${board}/t1`]: [() => detail(cleared ? null : 'Swift')()],
    [`POST ${actions}`]: [
      () => {
        cleared = true
        return refused('model_not_selected', 409)()
      },
    ],
  })
  await start().trigger('click')
  await page.getComponent(AgentStart).get('button').trigger('click')
  await flushPromises()
  expect(hub.to('POST', actions).map((r) => r.body)).toEqual([
    { action: 'start', model: 'Swift', revision: 0, assignment: 1 },
  ])
  expect(page.findComponent(AgentStart).exists()).toBe(false)
  expect(start().attributes('disabled')).toBeDefined()
  const editor = page.getComponent(CardModelEditor)
  expect(editor.text()).toContain('Choose a model before the agent can start.')
  expect(editor.text()).not.toContain('Board setting: Swift')
})

it('lets the owner replace a retired model only after the running lease expires', async () => {
  const path = '/api/v1/board'
  const running = {
    ...task,
    status: 'running',
    model: 'Retired',
    model_source: 'card',
    revision: 3,
    lease_expired: false,
    comment_count: 0,
  }
  let current = running
  const hub = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1' })],
    [`GET ${path}/model`]: [json({ model: null, models: ['Swift'], can_edit: true })],
    [`GET ${path}`]: [() => json({ tasks: [current] })()],
    [`GET ${path}/t1`]: [
      () =>
        json({
          task: current,
          can_edit: false,
          attempts: [
            {
              revision: 3,
              who: 'agent',
              model: 'Retired',
              cost_micro: null,
              result: null,
              note: null,
              answer: null,
            },
          ],
          comments: [],
          plan: { mode: 'classic' },
          cycles: [],
        })(),
    ],
    [`POST ${path}/t1/model`]: [
      () => {
        current = { ...running, status: 'ready', model: 'Swift' }
        return json({ replayed: false })()
      },
    ],
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  page = await mountSuspended(PersonalBoard, { route: '/board' })
  await flushPromises()
  await page.get('[data-id="t1"] a').trigger('click')
  const editor = () => page.getComponent(CardModelEditor)
  await vi.waitFor(() => expect(editor().text()).toContain('Retired'))
  expect(editor().findComponent(CardModelSelect).exists()).toBe(false)

  current = { ...running, lease_expired: true }
  document.dispatchEvent(new Event('visibilitychange'))
  await vi.waitFor(() => expect(editor().text()).toContain('lease expired'))
  expect(page.get('[data-id="t1"]').text()).toContain('lease expired')
  editor().getComponent(CardModelSelect).vm.$emit('update:modelValue', 'Swift')
  await editor().get('form').trigger('submit')
  await flushPromises()
  expect(hub.to('POST', `${path}/t1/model`).map((r) => r.body)).toEqual([
    { model: 'Swift', revision: 3 },
  ])
  expect(editor().text()).toContain('Swift · chosen for card')
  expect(editor().text()).not.toContain('lease expired')
  expect(document.body.textContent).toContain('Retired · Cost unavailable')
  expect(document.body.textContent).toContain('one conversation can cover several cards')
})

it('distinguishes a shared bill for split work from a known zero cost', async () => {
  const attempt = { who: 'agent', result: null, note: null, note_code: null, answer: null }
  page = await mountSuspended(TaskAttempts, {
    props: {
      people: boardPeople(),
      attempts: [
        { ...attempt, revision: 1, model: 'Swift', cost_micro: null },
        { ...attempt, revision: 2, model: 'Atlas', cost_micro: 0 },
      ],
    },
  })
  const [shared, free] = page.findAll('article')
  expect(shared!.text()).toContain('Swift · Cost unavailable')
  expect(shared!.text()).not.toContain('$')
  expect(page.text()).toContain('the lead and its executors share one bill')
  expect(free!.text()).toContain('Atlas · $0.00')
})
