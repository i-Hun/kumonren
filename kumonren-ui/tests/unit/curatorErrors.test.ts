import { expect, it } from 'vitest'
import { createI18n } from 'vue-i18n'
import { installCatalogs } from '../../app/utils/i18n'
import { problemText } from '../../app/utils/outcome'

const { global } = createI18n({ legacy: false, locale: 'en' })
installCatalogs(global)

it.each([
  [
    'unknown_run',
    404,
    'This curator run is no longer available.',
    'Этот запуск куратора больше недоступен.',
  ],
  ['unknown_scope', 404, 'This scope is no longer available.', 'Эта область больше недоступна.'],
  ['missing_scope', 422, 'Choose a scope and try again.', 'Выберите область и попробуйте ещё раз.'],
  [
    'future_error',
    409,
    'The hub refused: future_error (409).',
    'Хаб отклонил запрос: future_error (409).',
  ],
] as const)('presents %s in English and Russian', (code, status, en, ru) => {
  global.locale.value = 'en'
  const english = problemText({ code, status })
  global.locale.value = 'ru'
  const russian = problemText({ code, status })
  expect({ en: english, ru: russian }).toEqual({ en, ru })
})
