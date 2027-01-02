import { mountSuspended } from '@nuxt/test-utils/runtime'
import { afterEach, expect, it } from 'vitest'
import CuratorReport from '~/components/CuratorReport.vue'
import TaskCycles from '~/components/TaskCycles.vue'
import { noticeText } from '~/utils/notice'
import { noteText } from '~/utils/triggers'

const spent = 'The spending limit is used up. Tell your administrator.'

afterEach(() => {
  useNuxtApp().$i18n.locale.value = 'en'
})

it.each([
  ['person_limit_reached', 'Your spending limit is reached.'],
  ['limit_reached', spent],
  ['answer_refused', 'The answer was not accepted.'],
  ['goal: the judge failed: limit_reached', `the judge failed: ${spent}`],
  ['goal: the judge failed: answer_refused', 'the judge failed: The answer was not accepted.'],
  // What has no words and what somebody wrote stays.
  ['goal: the judge failed: Ask Ann why.', 'goal: the judge failed: Ask Ann why.'],
  ['goal: the judge failed: journal_refused', 'goal: the judge failed: journal_refused'],
  ['journal_refused', 'journal_refused'],
  ['goal: no progress: no_sandbox', 'goal: no progress: no_sandbox'],
  ['cycle', 'cycle'],
  ['Ask Ann about limit_reached', 'Ask Ann about limit_reached'],
])('words the note %s of a card', (note, words) => {
  expect(noticeText(note, null)).toBe(words)
})

it('words the reason of a run that failed after it did something', () => {
  const text = noticeText('person_limit_reached', 'failed_after_actions')
  expect(text).toContain('Reason: Your spending limit is reached.')
})

it('words a limit in the chosen language', () => {
  useNuxtApp().$i18n.locale.value = 'ru'
  expect(noticeText('person_limit_reached', null)).toBe('Достигнут ваш лимит расходов.')
  expect(noteText('person_limit_reached')).toBe('Достигнут ваш лимит расходов.')
})

it('words a check and a curator run that hit a limit', async () => {
  const cycle = { revision: 1, turn_id: null, exit_code: null, output: null, cost_micro: 0 }
  const cycles = await mountSuspended(TaskCycles, {
    props: {
      cost: 0,
      cycles: [
        { ...cycle, cycle: 1, verdict: 'judge_failed', gaps: 'limit_reached' },
        // The judge wrote this one.
        { ...cycle, cycle: 2, verdict: 'failed', gaps: 'no_sandbox' },
      ],
    },
  })
  const report = { moved: [], merged: [], removed: [], unchecked: [], stale: [] }
  const curator = await mountSuspended(CuratorReport, {
    props: { report: { ...report, error: 'model_unavailable' } },
  })

  expect(cycles.text()).toContain(spent)
  expect(cycles.text()).not.toContain('limit_reached')
  expect(cycles.text()).toContain('no_sandbox')
  expect(curator.text()).toContain('This model is no longer available.')
  for (const page of [cycles, curator]) page.unmount()
})
