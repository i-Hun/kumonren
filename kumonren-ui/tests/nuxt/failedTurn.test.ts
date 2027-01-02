import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import ConversationView from '~/components/ConversationView.vue'
import TurnSteps from '~/components/TurnSteps.vue'
import { useChatStore } from '~/stores/chat'
import { conversation, done, hubStandIn, json, numbered, turn } from '../hubStandIn'

afterEach(() => {
  useChatStore().forget()
  vi.unstubAllGlobals()
})

const failed = turn({ turn_id: 't2', state: 'failed', code: 'no_reports' })
const read = 'GET /api/v1/sessions/one'

async function open(...answers: ReturnType<typeof json>[]) {
  vi.stubGlobal('fetch', hubStandIn({ [read]: answers }).fetch)
  const page = await mountSuspended(ConversationView, {
    props: { address: { team: null, name: 'one' } },
  })
  await flushPromises()
  return page
}

it('does not interrupt for a turn that had failed before the page opened', async () => {
  const page = await open(json(conversation(done('First'), failed)))
  expect(page.text()).toContain('Failed: no_reports')
  expect(page.find('[role=alert]').exists()).toBe(false)
  page.unmount()
})

it('alerts for a turn that fails while the page is open', async () => {
  const running = turn({ turn_id: 't2' })
  const page = await open(
    json(conversation(done('First'), running)),
    json(conversation(done('First'), failed)),
  )
  await useChatStore().refresh()
  await flushPromises()
  expect(page.get('[role=alert]').text()).toContain('Failed: no_reports')
  page.unmount()
})

it('says in words why the turn of a quarantined agent failed', async () => {
  const held = turn({ turn_id: 't2', state: 'failed', code: 'agent_quarantined' })
  const page = await open(json(conversation(done('First'), held)))
  expect(page.text()).toContain('The agent is quarantined.')
  expect(page.text()).not.toContain('agent_quarantined')
  page.unmount()
})

it('counts completed steps in Russian without changing model names', async () => {
  const { $i18n } = useNuxtApp()
  const previous = $i18n.locale.value
  const step = { kind: 'model_call', model: 'Ready', outcome: 'answered', spare: false } as const
  const shown = await mountSuspended(TurnSteps, { props: { turn: turn(), steps: numbered(step) } })
  try {
    $i18n.locale.value = 'ru'
    for (const [count, words] of [
      [1, 'выполнен 1 шаг'],
      [2, 'выполнено 2 шага'],
      [5, 'выполнено 5 шагов'],
      [11, 'выполнено 11 шагов'],
      [21, 'выполнен 21 шаг'],
    ] as const) {
      await shown.setProps({ steps: numbered(...Array.from({ length: count }, () => step)) })
      expect(shown.get('summary .font-medium').text()).toBe(`В работе, ${words}`)
    }
    expect(shown.get('li').text()).toContain('Ready')
  } finally {
    $i18n.locale.value = previous
    shown.unmount()
  }
})

it('tells a refused model call from one without a known outcome', async () => {
  const step = (outcome: 'refused' | 'unknown') =>
    ({ kind: 'model_call', model: 'm-1', outcome, spare: false }) as const
  const props = { turn: turn(), steps: numbered(step('refused'), step('unknown')) }
  const shown = await mountSuspended(TurnSteps, { props })
  const notes = shown.findAll('li').map((line) => line.text())
  expect(notes[0]).toContain('Refused, nothing was charged')
  expect(notes[1]).toContain('The outcome is unknown')
  shown.unmount()
})

it('marks the request that waits with the hand, in the list of steps', async () => {
  const steps = numbered({ kind: 'approval', event: 'asked', tool: 'send', person: null })
  const hand = async (state: 'waiting' | 'done') => {
    const approval = {
      id: 'a',
      tool: 'send',
      arguments: '{}',
      action_digest: 'd',
      expires_at: '2026-12-25T15:00:00Z',
      earlier_outcome_unknown: false,
      waits_for: [],
    }
    const props = { turn: turn({ state, approval }), steps }
    const shown = await mountSuspended(TurnSteps, { props })
    return shown.find('li .text-error').exists()
  }
  expect(await hand('waiting')).toBe(true)
  expect(await hand('done')).toBe(false)
})
