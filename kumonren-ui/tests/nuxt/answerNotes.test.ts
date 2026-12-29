import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import TurnView from '~/components/TurnView.vue'
import { useSessionStore } from '~/stores/session'
import type { Turn } from '~/types/chat'
import { done, hubStandIn } from '../hubStandIn'

const disclosure = 'Answered by local (spare model).'
const original = JSON.stringify({ text: disclosure })
const spare = { kind: 'spare', model: 'local' } as const
const unknown = {
  kind: 'plan',
  calls: 3,
  done: 0,
  tool: 'crm/drop',
  reason: { code: 'outcome_unknown', params: {} },
} as const

async function show(turn: Turn) {
  return mountSuspended(TurnView, { props: { turn, liveText: '' } })
}

afterEach(() => {
  useNuxtApp().$i18n.locale.value = 'en'
  useSessionStore().speech = false
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

it('switches only the hub notes, leaving an identical agent line and the private draft alone', async () => {
  const hub = hubStandIn({ 'POST /api/v1/speech': [() => new Response('sound')] })
  vi.stubGlobal('fetch', hub.fetch)
  vi.spyOn(URL, 'createObjectURL').mockReturnValue('blob:answer')
  const session = useSessionStore()
  session.speech = true
  session.formKey = 'form'
  const page = await show(
    done(`${disclosure}\n\n${disclosure}`, {
      private_draft: 'My notes',
      presentation: {
        original,
        notes: [spare, { kind: 'unanswered', question: 'Which month?', fallback: 'May' }, unknown],
      },
    }),
  )
  expect(page.text()).toContain('No answer to "Which month?"')
  expect(page.text()).toContain(
    'The plan ended at call 1 of 3, crm/drop: nobody knows whether it was made.',
  )
  useNuxtApp().$i18n.locale.value = 'ru'
  await flushPromises()
  expect(page.text()).toContain('Ответила резервная модель local.')
  expect(page.text()).toContain('«Which month?»')
  expect(page.text()).toContain('по умолчанию: May.')
  expect(page.text()).toContain('1 из 3, crm/drop: неизвестно, был ли выполнен вызов')
  expect(page.text().split(disclosure)).toHaveLength(2)
  expect(page.text()).toContain('My notes')
  const listen = page.findAll('button').find((button) => button.text().includes('Прослушать'))!
  await listen.trigger('click')
  await flushPromises()
  expect(hub.to('POST', '/api/v1/speech')[0]?.body).toEqual({
    text: expect.stringMatching(
      /^Ответила резервная модель local\.[\s\S]*\n\nAnswered by local \(spare model\)\.$/,
    ),
  })
  page.unmount()
})

it('shows disclosures for comparisons without putting them in the raw model JSON', async () => {
  useNuxtApp().$i18n.locale.value = 'ru'
  const comparison = { deltas: [], aggregates: [] }
  const page = await show(
    done('', {
      answer: JSON.stringify({ ...comparison, note: disclosure }),
      presentation: {
        original: JSON.stringify(comparison),
        notes: [
          spare,
          { ...unknown, reason: { code: 'tool_error', params: { message: 'the gateway failed' } } },
          { ...unknown, done: 3, reason: null },
          { ...unknown, done: 1, reason: null },
        ],
      },
    }),
  )
  expect(page.text()).toContain('Ответила резервная модель local.')
  expect(page.text()).toContain('ошибка инструмента: the gateway failed')
  expect(page.text()).toContain('План выполнен')
  expect(page.text()).toContain('План завершён')
  expect(page.get('pre').text()).toBe(JSON.stringify(comparison))
  expect(page.text()).not.toContain(disclosure)
  page.unmount()
})

it('does not interpret disclosure-like text from a legacy response', async () => {
  useNuxtApp().$i18n.locale.value = 'ru'
  const page = await show(done(disclosure))
  expect(page.text()).toContain(disclosure)
  expect(page.text()).not.toContain('резервная модель')
  page.unmount()
})

it('names the model that stood in for a step while the turn goes on, and once after it', async () => {
  const step = (model: string, spare: boolean) =>
    ({ kind: 'model_call', model, outcome: 'answered', spare }) as const
  const steps = [step('own', false), step('local', true), step('local', true)]
  const line = 'A step of this answer was made by local (spare model).'
  const page = await show({ ...done(''), state: 'running', steps } as Turn)
  expect(page.text().split(line)).toHaveLength(2)
  // An answer from before the hub kept the note, and one that has it.
  await page.setProps({ turn: done('Ready', { steps }) })
  expect(page.text().split(line)).toHaveLength(2)
  const notes = [{ kind: 'spare_step', model: 'local' } as const]
  await page.setProps({ turn: done('Ready', { steps, presentation: { original, notes } }) })
  expect(page.text().split(line)).toHaveLength(2)
  useNuxtApp().$i18n.locale.value = 'ru'
  await flushPromises()
  expect(page.text()).toContain('Один из шагов выполнила резервная модель local.')
  await page.setProps({ turn: done('Ready', { steps: steps.slice(0, 1) }) })
  expect(page.text()).not.toContain('Один из шагов')
  page.unmount()
})
