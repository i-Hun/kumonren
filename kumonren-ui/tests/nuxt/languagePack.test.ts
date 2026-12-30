import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import Appearance from '~/pages/appearance.vue'
import SignIn from '~/components/SignIn.vue'
import installLanguage from '~/plugins/language.client'
import { useSessionStore } from '~/stores/session'
import { t } from '~/utils/i18n'
import { hubStandIn, json, refused } from '../hubStandIn'

const french = {
  version: 1,
  locale: 'fr',
  name: 'Français',
  messages: {
    'shell.language': 'Langue',
    'shell.appearance': 'Apparence',
    'boards.cardCount': '{n} carte | {n} cartes',
  },
}
const profile = (id: string, language: string) =>
  json({ person: { id, name: 'Same name' }, form_key: `key-${id}`, language })
const asset = 'GET /app/language-pack.json'
const missing = refused('not_found', 404)

afterEach(async () => {
  vi.stubGlobal('fetch', hubStandIn({ [asset]: [missing] }).fetch)
  await installLanguage(useNuxtApp())
  vi.unstubAllGlobals()
})

it('offers the reviewed language without changing the account or its English fallback', async () => {
  const hub = hubStandIn({
    [asset]: [json(french)],
    'GET /api/v1/me': [profile('one', 'ru'), profile('two', 'en'), profile('one', 'ru')],
    'PUT /api/v1/me/language': [
      refused('unavailable', 503),
      () => new Response(null, { status: 204 }),
    ],
  })
  vi.stubGlobal('fetch', hub.fetch)
  const session = useSessionStore()
  await session.load()
  await installLanguage(useNuxtApp())
  const page = await mountSuspended(Appearance)
  const select = page.get('select')
  expect(page.get('h1').text()).toBe('Оформление')
  expect(select.get('option[value=fr]').attributes('lang')).toBe('fr')
  expect(select.get('option[value=fr]').text()).toBe('Français')
  await select.setValue('fr')
  expect(page.get('h1').text()).toBe('Apparence')
  expect(t('shell.mainColor')).toBe('Main color')
  expect(t('boards.cardCount', { n: 2 }, 2)).toBe('2 cartes')
  expect(hub.to('PUT', '/api/v1/me/language')).toEqual([])

  await session.load()
  expect(page.get('h1').text()).toBe('Appearance')
  await session.load()
  expect(page.get('h1').text()).toBe('Apparence')
  await select.setValue('en')
  await flushPromises()
  expect(page.find('[role=alert]').exists()).toBe(true)
  expect(page.get('h1').text()).toBe('Apparence')
  await select.setValue('en')
  await flushPromises()
  expect(page.get('h1').text()).toBe('Appearance')
  await session.load()
  expect(page.get('h1').text()).toBe('Оформление')
  expect(hub.to('PUT', '/api/v1/me/language').map(({ body }) => body)).toEqual([
    { language: 'en' },
    { language: 'en' },
  ])
  page.unmount()
})

it('isolates the signed-out choice and drops it after the file is removed', async () => {
  const hub = hubStandIn({
    [asset]: [json(french), missing, json(french)],
    'GET /api/v1/sign-in': [json({ kind: 'token' })],
    'GET /api/v1/me': [profile('visitor', 'en')],
  })
  vi.stubGlobal('fetch', hub.fetch)
  await installLanguage(useNuxtApp())
  const session = useSessionStore()
  await session.expired()
  const page = await mountSuspended(SignIn)
  const select = page.get('select')
  expect(select.get('option[value=fr]').text()).toBe('Français')
  await select.setValue('fr')
  expect(t('shell.language')).toBe('Langue')
  await session.load()
  expect(t('shell.language')).toBe('Interface language')
  await session.expired()
  expect(t('shell.language')).toBe('Langue')
  await installLanguage(useNuxtApp())
  expect(select.find('option[value=fr]').exists()).toBe(false)
  expect(t('shell.language')).toBe('Interface language')
  await installLanguage(useNuxtApp())
  expect(select.get('option[value=fr]').text()).toBe('Français')
  expect(t('shell.language')).toBe('Interface language')
  page.unmount()
})

it.each([
  ['not JSON', () => new Response('{')],
  ['wrong version', json({ ...french, version: 2 })],
  ['unknown envelope property', json({ ...french, reviewed: true })],
  ['invalid tag', json({ ...french, locale: 'fr_XX' })],
  ['English variant', json({ ...french, locale: 'en-GB' })],
  ['Russian variant', json({ ...french, locale: 'ru-Cyrl' })],
  ['noncanonical tag', json({ ...french, locale: 'FR' })],
  ['unsafe name', json({ ...french, name: '<b>Français</b>' })],
  ['oversized body', () => new Response(' '.repeat(256 * 1024) + JSON.stringify(french))],
  ...Object.entries({
    'unknown key': { 'shell.notARealKey': 'Bonjour' },
    'namespace rather than a leaf': { shell: 'Bonjour' },
    'reserved segment': { 'shell.constructor.name': 'Bonjour' },
    'prototype segment': { 'shell.__proto__.name': 'Bonjour' },
    'empty value': { 'shell.appearance': '  ' },
    'non-text value': { 'shell.appearance': 12 },
    'nested value': { 'shell.appearance': { name: 'Apparence' } },
    markup: { 'shell.appearance': '<b>Apparence</b>' },
    'escaped markup': { 'shell.appearance': "{'\\u003c'}b>Apparence" },
    'invalid message syntax': { 'shell.appearance': 'Apparence {' },
    'linked message': { 'shell.appearance': '@:shell.language' },
    'placeholder mismatch': { 'boards.cardCount': '{n} carte | {total} cartes' },
  }).map(
    ([reason, bad]) =>
      [reason, json({ ...french, messages: { ...french.messages, ...bad } })] as const,
  ),
] as const)('rejects the whole pack for %s', async (_, reply) => {
  const hub = hubStandIn({ [asset]: [reply], 'GET /api/v1/me': [profile('one', 'ru')] })
  vi.stubGlobal('fetch', hub.fetch)
  const session = useSessionStore()
  await installLanguage(useNuxtApp())
  await session.load()
  const page = await mountSuspended(Appearance)
  expect(page.get('h1').text()).toBe('Оформление')
  expect(page.get('select').find('option[value=fr]').exists()).toBe(false)
  page.unmount()
})
