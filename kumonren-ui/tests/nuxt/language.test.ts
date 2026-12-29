import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import SignIn from '~/components/SignIn.vue'
import Appearance from '~/pages/appearance.vue'
import { useSessionStore } from '~/stores/session'
import { useChatStore } from '~/stores/chat'
import { t } from '~/utils/i18n'
import { dollars, microdollars } from '~/utils/money'
import { hubStandIn, json, noAnswer, refused } from '../hubStandIn'

const profile = (id: string, language: string | null) =>
  json({ person: { id, name: id }, form_key: `key-${id}`, language })
const saved = () => new Response(null, { status: 204 })

it('falls back to English for a key absent in the active language', () => {
  const { $i18n } = useNuxtApp()
  const previous = $i18n.locale.value
  try {
    $i18n.mergeLocaleMessage('en', { fallbackTest: 'Request failed' })
    $i18n.locale.value = 'ru'
    expect(t('fallbackTest')).toBe('Request failed')
  } finally {
    $i18n.locale.value = previous
  }
})

it('ignores a previous account’s late save after another person signs in', async () => {
  const slow = Promise.withResolvers<Response>()
  const hub = hubStandIn({
    'GET /api/v1/me': [profile('a', 'en'), profile('b', 'en')],
    'PUT /api/v1/me/language': [() => slow.promise],
  })
  vi.stubGlobal('fetch', hub.fetch)
  const session = useSessionStore()
  await session.load()
  const pending = session.chooseLanguage('ru')
  await session.load()
  slow.resolve(saved())
  await pending
  expect(session.person?.id).toBe('b')
  expect(t('shell.appearance')).toBe('Appearance')
})

afterEach(() => vi.unstubAllGlobals())

it('uses the first supported browser language and switches without losing the token or error', async () => {
  vi.stubGlobal('navigator', { languages: ['de', 'ru-RU', 'en'] })
  const hub = hubStandIn({
    'GET /api/v1/sign-in': [json({ kind: 'token' })],
    'POST /api/v1/browser-session': [refused('unauthorized', 401)],
  })
  vi.stubGlobal('fetch', hub.fetch)
  const session = useSessionStore()
  await session.expired()
  const page = await mountSuspended(SignIn)
  expect(page.get('h1').text()).toBe('Вход в Kumonren')
  expect([1, 2, 5, 11, 21].map((n) => t('boards.cardCount', { n }, n))).toEqual([
    '1 карточка',
    '2 карточки',
    '5 карточек',
    '11 карточек',
    '21 карточка',
  ])
  expect(dollars(1500001)).toContain('1,500001')
  expect(microdollars('1,500001')).toBe(1500001)
  await page.get('input').setValue('keep')
  await page.get('form').trigger('submit')
  await flushPromises()
  expect(page.get('[role=alert]').text()).toContain('токен')
  await page.get('select').setValue('en')
  expect(page.get('h1').text()).toBe('Sign in to Kumonren')
  expect(t('boards.cardCount', { n: 1 }, 1)).toBe('1 card')
  expect(page.get('[role=alert]').text()).toBe('This is not the token of this hub.')
  expect((page.get('input').element as HTMLInputElement).value).toBe('keep')
  expect(hub.to('PUT', '/api/v1/me/language')).toEqual([])
  page.unmount()
})

it('persists only a confirmed change, keeps drafts and never inherits another account’s choice', async () => {
  const hub = hubStandIn({
    'GET /api/v1/me': [profile('a', 'ru'), profile('b', null), profile('a', 'en')],
    'PUT /api/v1/me/language': [noAnswer, saved],
  })
  vi.stubGlobal('fetch', hub.fetch)
  const session = useSessionStore()
  await session.load()
  const chat = useChatStore()
  chat.drafts['/c/test'] = 'keep'
  const page = await mountSuspended(Appearance)
  expect(page.get('h1').text()).toBe('Оформление')
  await page.get('select').setValue('en')
  await flushPromises()
  expect(page.get('[role=alert]').text()).toContain('ответ')
  expect(page.get('h1').text()).toBe('Оформление')
  await page.get('select').setValue('en')
  await flushPromises()
  expect(page.get('h1').text()).toBe('Appearance')
  expect(chat.drafts['/c/test']).toBe('keep')
  const request = hub.to('PUT', '/api/v1/me/language')[1]!
  expect(request.body).toEqual({ language: 'en' })
  expect(request.headers.get('x-form-key')).toBe('key-a')
  vi.stubGlobal('navigator', { languages: ['ru'] })
  await session.load()
  expect(page.get('h1').text()).toBe('Оформление')
  await session.load()
  expect(page.get('h1').text()).toBe('Appearance')
  page.unmount()
})
