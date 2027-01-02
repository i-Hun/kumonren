import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import { RouterView } from 'vue-router'
import TaskActions from '~/components/TaskActions.vue'
import TaskAttempts from '~/components/TaskAttempts.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json } from '../hubStandIn'
import { boardPeople } from '../boardPeople'

const board = '/api/v1/board'
const card = {
  id: 't1',
  title: 'Check totals',
  body: 'Keep these notes',
  status: 'ready',
  assignee: 'agent',
  assignment: 3,
  revision: 0,
  model: 'Swift',
  model_source: 'card',
  waits_for: [],
  block: null,
  review_required: true,
  comment_count: 0,
  lease_expired: false,
}
const idea = { ...card, id: 'idea', title: 'Try a chart', assignee: 'draft', model: null }
const plan = { ...card, id: 'plan', title: 'List regions', assignee: null }
const stops = [
  'The card conversation was already in use.',
  'Could not open the card conversation.',
  'The card conversation was deleted.',
  'The agent needs input.',
  'The card run was stopped.',
  'Choose a model for this card before starting it.',
  'The model for this card is no longer available. Choose another model.',
  'the agent is quarantined',
  'The task that split off this part ended or ran out of time before the part was done. Unblock the card to run it again.',
  'The agent that this part was given to is not available.',
]
const codes = [
  'conversation_used',
  'conversation_not_opened',
  'conversation_deleted',
  'agent_needs_input',
  'run_stopped',
  'model_not_selected',
  'model_unavailable',
  'agent_quarantined',
  'part_stopped',
  'agent_gone',
]
const stopped = stops.map((note, i) => ({
  ...card,
  id: `s${i}`,
  status: 'blocked',
  block: { reason: 'needs_input', note, code: codes[i] },
}))
// The same words from the agent carry no code of the hub.
const written = stops.map((note, i) => ({
  ...card,
  id: `w${i}`,
  status: 'blocked',
  block: { reason: 'needs_input', note, code: null },
}))
const expired = { ...card, id: 'late', status: 'running', lease_expired: true }
let page: VueWrapper

afterEach(() => {
  page?.unmount()
  useNuxtApp().$i18n.locale.value = 'en'
  vi.unstubAllGlobals()
})

async function open(locale: 'en' | 'ru', route: string, routes = {}) {
  const hub = hubStandIn({
    'GET /api/v1/me': [
      json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key', language: locale }),
    ],
    [`GET ${board}/model`]: [json({ model: null, models: ['Swift'], can_edit: true })],
    [`GET ${board}`]: [json({ tasks: [idea, plan, expired, ...stopped] })],
    ...routes,
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  useNuxtApp().$i18n.locale.value = locale
  page = await mountSuspended(RouterView, { route })
  await flushPromises()
  return hub
}

const words = {
  en: {
    board: ['My board', 'Drafts', 'Draft', 'Chat plan', 'The agent’s lease expired', ...stops],
    drafts: 'Add to Drafts',
    held: 'Choose a model before the agent can start.',
    draft: 'Nothing starts until you assign this draft.',
    automatic: 'The agent starts automatically with Swift',
    refused: 'Remove the team review directive from the first line of this personal task.',
    task: ['Task details', 'Choose and save a model before assigning the task.', 'Assign'],
    attempts: ['Costs can be unavailable per attempt', 'Result files'],
    assigned: 'using your budget.',
  },
  ru: {
    board: [
      'Моя доска',
      'Черновики',
      'Черновик',
      'План из чата',
      'Время работы агента истекло',
      'Беседа карточки уже использовалась.',
      'Не удалось открыть беседу карточки.',
      'Беседа карточки удалена.',
      'Агенту нужны дополнительные данные.',
      'Работа над карточкой остановлена.',
      'Перед запуском выберите модель для этой карточки.',
      'Модель этой карточки больше недоступна. Выберите другую.',
      'Агент помещён в карантин.',
      'Задача, которая выделила эту часть, завершилась или исчерпала время раньше, чем часть была готова. Разблокируйте карточку, чтобы запустить её снова.',
      'Агент, которому поручена эта часть, недоступен.',
    ],
    drafts: 'Добавить в «Черновики»',
    held: 'Чтобы агент мог начать работу, выберите модель.',
    draft: 'Работа не начнётся, пока вы не назначите исполнителя черновику.',
    automatic: 'Агент начнёт автоматически с моделью Swift',
    refused: 'Уберите командную директиву проверки из первой строки этой личной задачи.',
    task: [
      'Подробности задачи',
      'Выберите и сохраните модель, прежде чем назначить задачу.',
      'Назначить',
    ],
    attempts: ['может быть неизвестна', 'Файлы результата'],
    assigned: 'за счёт вашего бюджета.',
  },
}

it.each(['en', 'ru'] as const)('shows the personal board in %s', async (locale) => {
  const text = words[locale]
  await open(locale, '/board')
  for (const word of text.board) expect(page.text()).toContain(word)
  expect(page.find(`[aria-label="${text.drafts}"]`).exists()).toBe(true)
  expect(page.text()).toContain(card.title)
  if (locale === 'ru') for (const stop of stops) expect(page.text()).not.toContain(stop)
  for (const [i] of stops.entries()) {
    expect(page.get(`[data-id="s${i}"]`).text()).toContain(text.board.at(i - stops.length))
  }
})

it.each(['en', 'ru'] as const)('explains creating personal cards in %s', async (locale) => {
  const text = words[locale]
  await open(locale, '/board?view=table', {
    [`POST ${board}`]: [json({ error: 'invalid_agent_review' }, 422)],
  })
  await page.get('[role="radio"][value="draft"]').trigger('click')
  expect(page.text()).toContain(text.draft)
  await page.get('[role="radio"][value="agent"]').trigger('click')
  expect(page.text()).toContain(text.held)
  await page.get('[role="radio"][value="me"]').trigger('click')
  await page.get('form input').setValue('Read the data')
  await page.get('form').trigger('submit')
  await flushPromises()
  expect(page.text()).toContain(text.refused)
})

it.each(['en', 'ru'] as const)('shows a personal task page in %s', async (locale) => {
  const text = words[locale]
  const file = { id: 'f1', name: 'chart.csv', bytes: 1, turn_id: 'r1', conversation: 'work/1' }
  const detail = (task: object) =>
    json({
      task,
      can_edit: true,
      attempts: [
        {
          revision: 1,
          who: 'agent',
          result: 'North report',
          note: null,
          answer: null,
          model: 'Swift',
          cost_micro: null,
          files: [file],
        },
      ],
      run: null,
      comments: [],
      plan: { mode: 'classic', start_at: null, start_note: null },
      cycles: [],
      stop_reason: null,
    })
  await open(locale, '/board/idea', { [`GET ${board}/idea`]: [detail(idea)] })
  await page.get('[role="radio"][value="agent"]').trigger('click')
  expect(page.find(`[aria-label="${text.task[0]}"]`).exists()).toBe(true)
  const actions = page.getComponent(TaskActions).text()
  expect(actions).toContain(text.task[1])
  expect(actions).toContain(text.task[2])
  const attempts = page.getComponent(TaskAttempts).text()
  expect(attempts).toContain(text.attempts[0])
  expect(page.find(`[aria-label="${text.attempts[1]}"]`).exists()).toBe(true)
  expect(attempts).toContain('North report')
  page.unmount()
  await open(locale, '/board/plan', {
    [`GET ${board}/plan`]: [detail({ ...idea, id: 'plan', assignee: 'agent', model: 'Swift' })],
  })
  expect(page.getComponent(TaskActions).text()).toContain(text.assigned)
})

it('distinguishes shared costs from zero and preserves the agent result and reviewer note', async () => {
  const attempt = {
    who: 'agent',
    result: 'Build passed',
    note: 'Looks good',
    note_code: null,
    answer: null,
  }
  const { $i18n } = useNuxtApp()
  $i18n.locale.value = 'en'
  page = await mountSuspended(TaskAttempts, {
    props: {
      people: boardPeople(),
      attempts: [
        { ...attempt, revision: 1, model: null, cost_micro: null },
        { ...attempt, revision: 2, model: 'Atlas', cost_micro: 0 },
      ],
    },
  })
  expect(page.text()).toContain('Model not recorded · Cost unavailable')
  expect(page.text()).toContain('Atlas · $0.00')
  $i18n.locale.value = 'ru'
  await flushPromises()
  const [shared, free] = page.findAll('article')
  expect(page.text()).toContain('не обязательно равна нулю')
  expect(shared!.text()).toContain('Модель не записана · Стоимость неизвестна')
  expect(shared!.text()).not.toContain('$')
  expect(shared!.text()).toContain('Build passed')
  expect(shared!.text()).toContain('Примечание: Looks good')
  expect(free!.text()).toMatch(/Atlas · 0,00\s+\$/)
})

it.each([board, '/api/v1/teams/ops/board'])(
  'keeps agent words identical to hub notices as written on %s',
  async (api) => {
    const route = api === board ? '/board' : '/teams/ops/board'
    await open('ru', route, {
      [`GET ${api}/model`]: [json({ model: null, models: ['Swift'], can_edit: true })],
      [`GET ${api}`]: [json({ tasks: [...written, stopped[6]] })],
    })
    for (const [i, note] of stops.entries()) {
      expect(page.get(`[data-id="w${i}"]`).text()).toContain(note)
    }
    expect(page.get('[data-id="s6"]').text()).toContain(words.ru.board.at(6 - stops.length))
  },
)

it.each(['en', 'ru'] as const)(
  'tells hub notes from written ones in history in %s',
  async (locale) => {
    const note = 'The model for this card is no longer available. Choose another model.'
    const attempt = { who: 'agent', result: null, answer: null, model: 'Swift', cost_micro: null }
    useNuxtApp().$i18n.locale.value = locale
    page = await mountSuspended(TaskAttempts, {
      props: {
        people: boardPeople(),
        attempts: [
          { ...attempt, revision: 1, note, note_code: 'model_unavailable' },
          { ...attempt, revision: 2, note, note_code: null },
        ],
      },
    })
    const [system, own] = page.findAll('article')
    expect(system!.text()).toContain(locale === 'en' ? note : words.ru.board.at(6 - stops.length))
    expect(own!.text()).toContain(note)
  },
)
