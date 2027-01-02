import { afterEach, expect, it } from 'vitest'
import { noticeText } from '~/utils/notice'

afterEach(() => {
  useNuxtApp().$i18n.locale.value = 'en'
})

it.each([
  [
    'en',
    'The run failed after it had already done something. Check what was done before you start it again. Reason: This request used up its spending limit. Write “continue” to go on with a new one.',
    'A restore from backup stopped this card. Check what was done before you start it again.',
  ],
  [
    'ru',
    'Запуск не удался, когда часть действий уже была выполнена. Проверьте, что сделано, прежде чем запускать снова. Причина: Запрос израсходовал свой лимит денег. Напишите «продолжай», чтобы начать следующий.',
    'Карточку остановило восстановление из копии. Проверьте, что сделано, прежде чем запускать снова.',
  ],
] as const)('says why a card waits for its person in %s', (locale, acted, restored) => {
  useNuxtApp().$i18n.locale.value = locale
  expect(noticeText('turn_limit_reached', 'failed_after_actions')).toBe(acted)
  expect(noticeText('Stopped by a restore.', 'restored')).toBe(restored)
})
