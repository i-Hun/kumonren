import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, expect, it } from 'vitest'
import CardCheck from '~/components/CardCheck.vue'
import TaskAttempts from '~/components/TaskAttempts.vue'
import { noticeText } from '~/utils/notice'
import { boardPeople } from '../boardPeople'

let page: VueWrapper

afterEach(() => {
  page?.unmount()
  useNuxtApp().$i18n.locale.value = 'en'
})

const attempt = {
  who: 'agent',
  result: null,
  answer: null,
  model: 'Swift',
  cost_micro: null,
}
const opening = 'Could not open the card conversation.'
const deadline = 'review: deadline reached'

const invalidEvidence = 'review: missing or invalid review evidence'

it.each([
  ['en', 'A person', invalidEvidence, 'acceptance by a person'],
  [
    'ru',
    'Человек',
    'Проверка остановлена: подтверждение проверки отсутствует или неверно.',
    'приёмка человеком',
  ],
] as const)(
  'shows the handoff below who checks, in %s',
  async (locale, person, reason, missing) => {
    useNuxtApp().$i18n.locale.value = locale
    page = await mountSuspended(CardCheck, {
      props: {
        check: {
          by: ['person'],
          missing: ['person'],
          evidence: true,
          criteria: 'The totals agree.',
          policy: {
            verifier: 'company/verifier',
            reviewer: 'company/reviewer',
            checks: ['totals'],
            max_attempts: 3,
            deadline: 1893456000,
            budget_micro: 500000,
            artifact: null,
            change: null,
          },
          handoff: { note: invalidEvidence, code: 'review_invalid_evidence' },
        },
      },
    })
    expect(page.get('h2 + p').text()).toBe(person)
    expect(page.get('h2 + p + p').text()).toBe(reason)
    expect(page.findAll('li').map((entry) => entry.text())).toEqual([missing])
  },
)

it.each([
  ['en', opening, deadline],
  ['ru', 'Не удалось открыть беседу карточки.', 'Проверка остановлена: истёк срок.'],
] as const)('keeps the opening failure and the review stop apart in %s', async (locale, a, b) => {
  useNuxtApp().$i18n.locale.value = locale
  const review_stop = { note: deadline, code: 'review_deadline' as const }
  page = await mountSuspended(TaskAttempts, {
    props: {
      people: boardPeople(),
      attempts: [
        {
          ...attempt,
          revision: 1,
          note: `${opening}\n${deadline}`,
          note_code: 'conversation_not_opened',
          review_stop,
        },
        // Written words stay, also when they read like the stop before them.
        {
          ...attempt,
          revision: 2,
          note: `${deadline}\n${deadline}`,
          note_code: null,
          review_stop,
        },
        { ...attempt, revision: 3, note: deadline, note_code: null, review_stop },
        { ...attempt, revision: 4, note: deadline, note_code: null },
      ],
    },
  })
  await flushPromises()
  const notes = page.findAll('article').map((article) => article.findAll('p').at(-1)!.text())
  expect(notes[0]).toContain(`${a}\n${b}`)
  expect(notes[1]).toContain(`${deadline}\n${b}`)
  expect(notes[2]).toContain(b)
  if (locale === 'ru') expect(notes[2]).not.toContain(deadline)
  expect(notes[3]).toContain(deadline)
})

it.each([
  ['review_deadline', 'Проверка остановлена: истёк срок.'],
  ['review_budget', 'Проверка остановлена: бюджет исчерпан.'],
  [
    'review_unauthorized',
    'Проверка остановлена: у запустившего её пользователя больше нет права на это.',
  ],
] as const)('translates a card blocked by %s only by its code', (code, russian) => {
  const stored = 'review: stored words'
  useNuxtApp().$i18n.locale.value = 'ru'
  expect(noticeText(stored, code)).toBe(russian)
  expect(noticeText(stored, null)).toBe(stored)
})
