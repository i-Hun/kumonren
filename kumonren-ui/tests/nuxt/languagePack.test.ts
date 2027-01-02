import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import BoardGraph from '~/components/BoardGraph.vue'
import LanguageChoice from '~/components/LanguageChoice.vue'
import Appearance from '~/pages/appearance.vue'
import SignIn from '~/components/SignIn.vue'
import installLanguage from '~/plugins/language.client'
import { useSessionStore } from '~/stores/session'
import { interfaceLocale, t } from '~/utils/i18n'
import { ended, hubStandIn, json, noAnswer, refused } from '../hubStandIn'
import { boardPeople } from '../boardPeople'

const french = {
  version: 1,
  locale: 'fr',
  name: 'Français',
  messages: {
    'shell.language': 'Langue',
    'shell.appearance': 'Apparence',
    'boards.cardCount': '{n} carte | {n} cartes',
    'boards.dependencies': 'Dépendances',
  },
}
const profile = (id: string, language: string, formKey = `key-${id}`) =>
  json({ person: { id, name: 'Same name' }, form_key: formKey, language })
const packChoice = (id: string) => localStorage.getItem(`kumonren:language-pack:person:${id}`)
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
    'GET /api/v1/me': [
      profile('one', 'ru'),
      profile('two', 'en'),
      profile('one', 'ru'),
      profile('one', 'ru', 'refreshed'),
    ],
    'PUT /api/v1/me/language': [refused('unavailable', 503), ended],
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
  const failure = page.get('[role=alert]').text()
  expect(page.get('h1').text()).toBe('Apparence')
  await session.load()
  expect(page.get('[role=alert]').text()).toBe(failure)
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

it('updates the accessible graph label in place between English and French', async () => {
  const hub = hubStandIn({
    [asset]: [json(french)],
    'GET /api/v1/me': [profile('one', 'en')],
    'PUT /api/v1/me/language': [ended],
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  await installLanguage(useNuxtApp())
  const graph = await mountSuspended(BoardGraph, {
    props: { tasks: [], busy: false, people: boardPeople(), personal: true },
  })
  const picker = await mountSuspended(LanguageChoice)
  try {
    const region = graph.get('[role=region]').element
    expect(region.getAttribute('aria-label')).toBe('Task dependencies')
    await picker.get('select').setValue('fr')
    expect(region.getAttribute('aria-label')).toBe('Dépendances')
    await picker.get('select').setValue('en')
    await flushPromises()
    expect(graph.get('[role=region]').element).toBe(region)
    expect(region.getAttribute('aria-label')).toBe('Task dependencies')
  } finally {
    graph.unmount()
    picker.unmount()
  }
})

it('keeps a pending built-in save through a same-account form-key refresh', async () => {
  const reply = Promise.withResolvers<Response>()
  const sent = Promise.withResolvers<string | null>()
  const hub = hubStandIn({
    [asset]: [json(french)],
    'GET /api/v1/me': [profile('one', 'en'), profile('one', 'en', 'new-key')],
    'PUT /api/v1/me/language': [
      ({ headers }) => {
        sent.resolve(headers.get('x-form-key'))
        return reply.promise
      },
    ],
  })
  vi.stubGlobal('fetch', hub.fetch)
  await installLanguage(useNuxtApp())
  const session = useSessionStore()
  await session.load()
  await session.chooseLanguage('fr')
  const pending = session.chooseLanguage('ru')
  try {
    expect(await sent.promise).toBe('key-one')
    await session.load()
    expect(session.formKey).toBe('new-key')
    expect(session.savingLanguage).toBe(true)
    expect(interfaceLocale()).toBe('fr')
    expect(packChoice('one')).toBe('fr')
  } finally {
    reply.resolve(ended())
    await pending
  }
  expect(session.savingLanguage).toBe(false)
  expect(interfaceLocale()).toBe('ru')
  expect(packChoice('one')).toBeNull()
})

it.each(['account change', 'expiry and re-entry'])(
  'does not let a stale save complete across %s',
  async (transition) => {
    const oldReply = Promise.withResolvers<Response>()
    const oldSent = Promise.withResolvers<undefined>()
    const newReply = Promise.withResolvers<Response>()
    const next = transition === 'account change' ? 'two' : 'one'
    const hub = hubStandIn({
      [asset]: [json(french)],
      'GET /api/v1/me': [profile('one', 'en'), profile(next, 'en', 'new-key')],
      'GET /api/v1/sign-in': [json({ kind: 'token' })],
      'PUT /api/v1/me/language': [
        () => {
          oldSent.resolve(undefined)
          return oldReply.promise
        },
        () => newReply.promise,
      ],
    })
    vi.stubGlobal('fetch', hub.fetch)
    await installLanguage(useNuxtApp())
    const session = useSessionStore()
    await session.load()
    await session.chooseLanguage('fr')
    const oldSave = session.chooseLanguage('en')
    await oldSent.promise
    if (next === 'one') await session.expired()
    await session.load()
    await session.chooseLanguage('fr')
    const newSave = session.chooseLanguage('ru')
    try {
      oldReply.resolve(ended())
      await oldSave
      expect(session.savingLanguage).toBe(true)
      expect(interfaceLocale()).toBe('fr')
      expect(packChoice('one')).toBe('fr')
      expect(packChoice(next)).toBe('fr')
    } finally {
      newReply.resolve(ended())
      await newSave
    }
    expect(interfaceLocale()).toBe('ru')
    expect(packChoice(next)).toBeNull()
    if (next !== 'one') expect(packChoice('one')).toBe('fr')
  },
)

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

const broken = () =>
  new Response(new ReadableStream({ start: (body) => body.error(new TypeError('network')) }))

it.each([
  ['the hub does not answer', noAnswer],
  ['the hub is unavailable', refused('unavailable', 503)],
  ['the answer breaks off', broken],
])('keeps the choice for the next load when %s', async (_, reply) => {
  const hub = hubStandIn({
    [asset]: [json(french), reply, json(french)],
    'GET /api/v1/me': [profile('one', 'en')],
  })
  vi.stubGlobal('fetch', hub.fetch)
  await installLanguage(useNuxtApp())
  const session = useSessionStore()
  await session.load()
  await session.chooseLanguage('fr')

  await installLanguage(useNuxtApp())
  expect(session.pack).toBeNull()
  expect(interfaceLocale()).toBe('en')
  await installLanguage(useNuxtApp())
  expect(interfaceLocale()).toBe('fr')
})

it('lets a built-in language replace the choice while the pack cannot be read', async () => {
  const hub = hubStandIn({
    [asset]: [json(french), refused('unavailable', 503), json(french)],
    'GET /api/v1/me': [profile('one', 'en')],
    'PUT /api/v1/me/language': [ended],
  })
  vi.stubGlobal('fetch', hub.fetch)
  await installLanguage(useNuxtApp())
  const session = useSessionStore()
  await session.load()
  await session.chooseLanguage('fr')

  await installLanguage(useNuxtApp())
  await session.chooseLanguage('ru')
  await installLanguage(useNuxtApp())
  expect(interfaceLocale()).toBe('ru')
})

it.each([
  ['not JSON', () => new Response('{')],
  ['not UTF-8', () => new Response(new Uint8Array([0x22, 0xff, 0x22]))],
])('drops the choice when the file becomes %s', async (_, reply) => {
  const hub = hubStandIn({
    [asset]: [json(french), reply],
    'GET /api/v1/me': [profile('one', 'en')],
  })
  vi.stubGlobal('fetch', hub.fetch)
  await installLanguage(useNuxtApp())
  const session = useSessionStore()
  await session.load()
  await session.chooseLanguage('fr')
  await installLanguage(useNuxtApp())
  expect(packChoice('one')).toBeNull()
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
