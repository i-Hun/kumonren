import { expect, it } from 'vitest'
import { checkCatalogs, checkSource } from '../../scripts/i18n'
import { browserLanguage } from '../../app/utils/i18n'
import { pluralRules } from '../../i18n/rules'

it('matches regional preferences in order with an English fallback', () => {
  expect(browserLanguage(['zh', 'RU-ru', 'en'])).toBe('ru')
  expect(browserLanguage(['en-GB', 'ru'])).toBe('en')
  expect(browserLanguage(['fr', 'russian'])).toBe('en')
  expect(browserLanguage([])).toBe('en')
})

it('selects Russian forms for ones, teens and compound numbers', () => {
  expect([1, 2, 5, 11, 21, 22, 112].map(pluralRules.ru)).toEqual([0, 1, 2, 2, 0, 1, 2])
})

it('rejects missing or extra translations and changed placeholders', () => {
  const en = { greeting: 'Hi {name}', cancel: 'Cancel' }
  const ru = { greeting: 'Привет, {user}', send: 'Отправить' }
  expect(checkCatalogs(en, ru)).toEqual(
    expect.arrayContaining([
      expect.stringContaining('greeting'),
      expect.stringContaining('cancel'),
      expect.stringContaining('send'),
    ]),
  )
  expect(
    checkCatalogs(
      { time: '{count} day | {count} days' },
      {
        time: '{count} день | {count} дня | {count} дней',
      },
    ),
  ).toEqual([])
})

it('rejects a lost parameter in just one Russian plural form', () => {
  expect(
    checkCatalogs({ count: '{n} day | {n} days' }, { count: '{n} день | дня | {n} дней' }),
  ).toEqual([expect.stringContaining('count')])
})

it.each([
  ['Actions.vue', '<template><button>Retry</button></template>'],
  ['Icon.vue', '<template><button aria-label="Delete" /></template>'],
  ['Form.vue', `<template><input :placeholder="ok ? 'Search' : 'Wait'" /></template>`],
  ['Failure.vue', `<template>{{ ok ? 'Saved' : 'Failed' }}</template>`],
  ['error.ts', `export function fail() { return 'Please try again.' }`],
  ['notice.ts', `toast.add({ title: 'Ошибка' })`],
  ['notice.ts', 'const message = `User ${name} signed out`'],
  ['notice.ts', `problem.value = 'Failed'`],
  ['notice.ts', `const statusLabel = 'Queued'`],
  ['notice.ts', `const failure = ref('Connection failed: retry')`],
])('rejects untranslated UI in %s: %s', (file, source) => {
  expect(checkSource(file, source)).not.toEqual([])
})

it('allows protocol values, translated labels and personal content', () => {
  expect(
    checkSource(
      'Chat.vue',
      `<template><button type="submit" :aria-label="t('chat.send')">{{ message.text }}</button></template>`,
    ),
  ).toEqual([])
})
