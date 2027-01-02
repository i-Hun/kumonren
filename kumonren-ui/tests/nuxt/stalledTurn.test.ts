import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import ConversationView from '~/components/ConversationView.vue'
import StatusLine from '~/components/StatusLine.vue'
import { useChatStore } from '~/stores/chat'
import {
  conversation,
  done,
  event,
  hubStandIn,
  json,
  numbered,
  openStream,
  stepsPage,
  turn,
} from '../hubStandIn'

const path = '/api/v1/sessions/one'

const steps = numbered({ kind: 'model_call', model: 'Ready', outcome: 'not_yet', spare: false })

async function open(...answers: (() => Response)[]) {
  const stream = openStream()
  const hub = hubStandIn({
    [`GET ${path}`]: answers,
    'GET /api/v1/turns/t1/events': [stream.answer],
    'GET /api/v1/turns/t1/steps': [stepsPage(steps)],
    [`POST ${path}/turns/t1/stop`]: [json({})],
    'GET /api/v1/agents': [json({ model: 'm-1', models: ['m-1'] })],
    'GET /api/v1/written-agents': [json({ agents: [] })],
  })
  vi.stubGlobal('fetch', hub.fetch)
  const page = await mountSuspended(ConversationView, {
    props: { address: { team: null, name: 'one' } },
  })
  await flushPromises()
  return { page, stream, hub }
}

afterEach(() => {
  useChatStore().forget()
  vi.unstubAllGlobals()
})

it('warns once about the affected step through recovery and clears the warning on progress', async () => {
  const running = json(conversation(turn()))
  const stalled = turn({
    stall: { step: 'search', reason: 'no_progress', controls: ['wait', 'stop'] },
  })
  const recovering = { ...conversation(stalled), cost: { settled_micro: 12000, held_micro: 0 } }
  const { page, stream } = await open(
    running,
    json(conversation(stalled)),
    json(recovering),
    running,
  )
  expect(page.find('[role=alert]').exists()).toBe(false)
  stream.send(event(1, 'turn.stalled'))
  await flushPromises()
  const warning = page.get('[role=alert]')
  expect(warning.text()).toContain('No recent progress on search')
  expect(warning.text()).toContain('Wait for automatic recovery or choose Stop')
  expect(page.get('[role=status]').text()).toContain('Stalled')
  expect(page.text()).not.toContain('Working')
  expect(page.findAll('button').filter((button) => button.text() === 'Stop')).toHaveLength(1)

  stream.send(event(1, 'turn.stalled'))
  stream.send(event(2, 'turn.recovering'))
  await flushPromises()
  expect(page.text()).toContain('$0.012')
  expect(page.get('[role=alert]').element).toBe(warning.element)
  stream.send(event(3, 'turn.progressed'))
  await flushPromises()
  expect(page.find('[role=alert]').exists()).toBe(false)
  expect(page.get('[role=status]').text()).toContain('Working')
  page.unmount()
})

async function inRussian(check: () => void) {
  const { locale } = useNuxtApp().$i18n
  const previous = locale.value
  try {
    locale.value = 'ru'
    await flushPromises()
    check()
  } finally {
    locale.value = previous
    await flushPromises()
  }
}

it('translates a stalled step and the available recovery options in place', async () => {
  const stalled = turn({
    step_count: 1,
    stall: { step: 'model', reason: 'no_progress', controls: ['wait', 'stop'] },
  })
  const { page } = await open(json(conversation(stalled)))
  const warning = page.get('[role=alert]')
  await inRussian(() => {
    expect(page.get('[role=status]').text()).toContain('Нет прогресса')
    expect(page.getComponent(StatusLine).text()).toContain('Запрос к модели')
    expect(page.get('summary').text()).toContain('Пока 1 шаг')
    expect(page.text()).toContain('Ready')
    expect(warning.text()).toContain('Давно нет прогресса на шаге «Запрос к модели»')
    expect(warning.text()).toContain(
      'Дождитесь автоматического восстановления или нажмите «Остановить»',
    )
  })
  expect(warning.text()).toContain('No recent progress on the model request')
  page.unmount()
})

it.each([
  [
    'outcome_unknown',
    'The action may already have taken effect',
    'Возможно, действие уже выполнено. Агент не будет его повторять.',
  ],
  [
    'recovery_limit',
    'Automatic recovery reached its limit',
    'Лимит попыток автоматического восстановления исчерпан.',
  ],
] as const)(
  'explains a safe pause (%s) and offers Stop, not a retry',
  async (reason, why, whyRu) => {
    const stalled = turn({
      stall: { step: 'send_report', reason: 'no_progress', controls: ['wait', 'stop'] },
    })
    const paused = turn({
      state: 'waiting',
      stall: { step: 'send_report', reason, controls: ['stop'] },
    })
    const { page, stream, hub } = await open(
      json(conversation(stalled)),
      json(conversation(paused)),
      json(conversation(turn({ state: 'stopped' }))),
    )
    expect(page.get('[role=alert]').text()).toContain('send_report')
    await page.get('textarea').setValue('Keep this draft')
    stream.send(event(1, 'turn.paused'))
    await flushPromises()
    expect(page.get('[role=status]').text()).toContain('Paused')
    expect(page.text()).not.toMatch(/automatic recovery or|question|Resume/i)
    expect(page.text()).toContain('Paused at send_report')
    expect(page.text()).toContain(why)
    expect(page.text()).toContain('Check the result in the other system')
    expect(page.text()).toContain('Stop and send a new message')
    expect(page.find('button[aria-label=Send]:enabled').exists()).toBe(false)
    await inRussian(() => {
      expect(page.get('[role=status]').text()).toContain('Пауза')
      expect(page.text()).toContain('Пауза на шаге «send_report»')
      expect(page.text()).toContain(
        `${whyRu} Проверьте результат в другой системе. Затем решите, стоит ли нажать «Остановить» и отправить новое сообщение.`,
      )
      const draft = page.get('textarea')
      expect(draft.attributes('placeholder')).toBe('Ход приостановлен')
      expect(draft.element.disabled).toBe(true)
      expect(draft.element.value).toBe('Keep this draft')
      expect(page.find('button[aria-label="Отправить"]').exists()).toBe(false)
    })
    const stop = page.findAll('button').find((button) => button.text() === 'Stop')
    await stop!.trigger('click')
    await flushPromises()
    expect(hub.to('POST', `${path}/turns/t1/stop`)).toHaveLength(1)
    expect(page.text()).toContain('Stopped.')
    expect(page.text()).not.toContain('Paused')
    expect(page.get('textarea').element.value).toBe('Keep this draft')
    page.unmount()
  },
)

it('offers only the controls the hub grants and clears a stall on completion', async () => {
  const stalled = turn({ stall: { step: 'search', reason: 'no_progress', controls: ['wait'] } })
  const { page, stream } = await open(
    json(conversation(stalled)),
    json(conversation(done('Found'))),
  )
  expect(page.get('[role=alert]').text()).toContain('Wait for automatic recovery')
  expect(page.text()).not.toContain('Stop')
  stream.send(event(1, 'turn.done'))
  await flushPromises()
  expect(page.text()).toContain('Found')
  expect(page.find('[role=alert]').exists()).toBe(false)
  expect(page.get('[role=status]').text()).toContain('Ready')
  page.unmount()
})

it('does not prompt someone without permission to stop a paused turn', async () => {
  const paused = turn({
    state: 'waiting',
    stall: { step: 'tool_result', reason: 'outcome_unknown', controls: [] },
  })
  const { page } = await open(json(conversation(paused)))
  expect(page.text()).toContain('Check the result in the other system')
  expect(page.text()).not.toMatch(/Stop|Resume|send a new message/)
  await inRussian(() => {
    expect(page.text()).toContain('Пауза на шаге «Результат вызова инструмента»')
    expect(page.getComponent(StatusLine).text()).toContain('Результат вызова инструмента')
    expect(page.text()).not.toMatch(/Остановить|отправить новое сообщение|tool_result/)
  })
  page.unmount()
})

it('ignores a scroll event that arrives after the person has left the conversation', async () => {
  const { page } = await open(json(conversation(turn())))
  const region = page.get('[role=region]').element
  // The DOM does not rethrow what a listener throws: it reports it on the window.
  const thrown = vi.fn()
  const report = (event: ErrorEvent) => thrown(event.error)
  window.addEventListener('error', report)
  try {
    page.unmount()
    region.dispatchEvent(new Event('scroll'))
    expect(thrown).not.toHaveBeenCalled()
  } finally {
    window.removeEventListener('error', report)
  }
})
