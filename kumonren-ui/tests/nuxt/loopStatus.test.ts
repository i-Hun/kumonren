import { afterEach, describe, expect, it } from 'vitest'
import { failedTurnText } from '~/utils/outcome'
import { startsText, type Trigger } from '~/utils/triggers'

const loop: Trigger = {
  id: 'l1',
  name: 'Watch the order',
  prompt: 'Check the order',
  team: null,
  conversation: 'one',
  next_at: null,
  paused: false,
  script: null,
  destination: null,
  report: 'kept',
  loop: 'active',
}

const ended = (code: string) => startsText({ ...loop, loop: code })

describe('when a loop starts', () => {
  it('is running, not finished, without a next start', () => {
    expect(startsText(loop)).toBe('A loop: a run is in progress.')
  })

  it('names the next run', () => {
    const text = startsText({ ...loop, next_at: '2027-01-04T05:00:00Z' })
    expect(text).toContain('A loop. Next run on ')
    expect(text).not.toContain('Once')
  })

  it('only says it is a loop while paused', () => {
    expect(startsText({ ...loop, paused: true })).toBe('A loop.')
    expect(startsText({ ...loop, paused: true, next_at: '2027-01-04T05:00:00Z' })).toBe('A loop.')
  })

  it.each([
    ['repeat_limit', 'It reached its number of runs.'],
    ['condition_met', 'The stop condition is met.'],
    ['spend_limit', 'The spending limit does not cover the next model request.'],
    ['tick_failed', 'A run failed.'],
    ['tick_stopped', 'A run was stopped.'],
    ['message_cancelled', 'The message was cancelled.'],
    ['conversation_gone', 'The conversation is not there any more.'],
    ['judge_provider_failed', 'The stop condition could not be checked.'],
    ['judge_outcome_unknown', 'The stop condition could not be checked.'],
    ['person_limit_reached', 'Your spending limit is reached.'],
    ['quite_new', 'quite_new'],
  ])('says why it ended: %s', (code, reason) => {
    expect(ended(code)).toBe(`Loop ended: ${reason}`)
  })

  describe('in Russian', () => {
    let previous: 'en' | 'ru'
    afterEach(() => {
      useNuxtApp().$i18n.locale.value = previous
    })

    it('says that the loop ended', () => {
      const { $i18n } = useNuxtApp()
      previous = $i18n.locale.value
      $i18n.locale.value = 'ru'
      expect(ended('spend_limit')).toBe(
        'Цикл завершён: Лимит расходов не покрывает следующий запрос к модели.',
      )
    })
  })
})

it('words a turn refused by the spending limit of its loop', () => {
  expect(failedTurnText('loop_spend_limit')).toBe(
    'The spending limit of the loop does not cover the next model request, so the loop has ended. Start a new loop with a higher limit.',
  )
})

it('says in words why a turn hit a limit, and what to do', () => {
  expect(failedTurnText('turn_limit_reached')).toContain('Write “continue” in a new message')
  expect(failedTurnText('turn_request_limit_reached')).toContain(
    'Write “continue” in a new message',
  )
  expect(failedTurnText('budget_exhausted')).toBe('The budget is used up.')
})

it('says that a completed answer was not accepted', () => {
  expect(failedTurnText('answer_refused')).toBe('The answer was not accepted.')
})

it('shows the public no_reports code only for an exact match', () => {
  expect(failedTurnText('no_reports')).toBe('Failed: no_reports')
  expect(failedTurnText('no_reports_internal')).toBe('Failed')
})

it.each([
  'Provider rejected request: private details',
  'internal_route_failed',
  'field',
  'refused',
])('hides the raw turn failure: %s', (code) => {
  expect(failedTurnText(code)).toBe('Failed')
})
