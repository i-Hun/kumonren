import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import WikiList from '~/pages/wiki/index.vue'
import { useSessionStore } from '~/stores/session'
import { dateTime } from '~/utils/dateTime'
import { ended, hubStandIn, json, refused } from '../hubStandIn'

const endpoint = '/api/v1/wiki/sources'
const source = {
  server: 'tickets',
  kind: 'tracker',
  minutes: 30,
  last_success: '2027-01-04T05:00:00Z',
  error: 'sync_failed',
}
const page = {
  server: source.server,
  kind: source.kind,
  title: 'Deploy #42',
  body: '<img src=x onerror=alert(1)>\nRelease on Monday.',
  url: 'https://tracker.example/issues/42?tab=all#comment',
  version: 'r3',
}
const reading = {
  may_manage: false,
  sources: [source],
  pages: [page],
  next: 0,
  checks: [
    { id: 'wiki-1', title: 'Roadmap', issues: ['broken_link', 'missing_citation', 'stale'] },
  ],
}
type Reply = () => Response | Promise<Response>

async function open(
  reads: Reply[],
  puts: Reply[] = [ended],
  options: { team?: string; routes?: Parameters<typeof hubStandIn>[0] } = {},
) {
  const hub = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'reader', name: 'Ann' }, form_key: 'key' })],
    'GET /api/v1/agents': [json({ teams: ['ops', 'app'], models: ['m-1'], model: 'm-1' })],
    'GET /api/v1/sessions': [json({ sessions: [], active: [], next_cursor: null })],
    'GET /api/v1/spend': [json({})],
    'GET /api/v1/wiki/pages': [json({ pages: [] })],
    'GET /api/v1/connections': [
      json({
        connections: [
          { server: 'former', connected: true, description: '', at_sign_in: false },
          { server: 'other', connected: false, description: 'Not signed in', at_sign_in: false },
          { server: 'code', connected: true, description: 'Code host', at_sign_in: false },
        ],
      }),
    ],
    'GET /api/v1/wiki/settings': [
      json({
        installation: { enabled: true, may_change: false },
        personal: { enabled: true, may_change: true },
        collection: { paused: false, last_at: '', changes: 0, tokens: 0, pages: [] },
        teams: ['ops', 'app'].map((team) => ({ team, enabled: true, may_change: true })),
      }),
    ],
    'GET /api/v1/wiki/sharing': [json({ teams: [], links: [] })],
    [`GET ${endpoint}`]: reads,
    [`PUT ${endpoint}`]: puts,
    ...options.routes,
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  const list = await mountSuspended(WikiList, {
    route: options.team ? `/teams/${options.team}/wiki` : '/wiki?team=ops',
    props: { team: options.team },
  })
  await flushPromises()
  return { hub, list }
}

async function press(list: VueWrapper, label: string) {
  const button = list.findAll('button').find((one) => one.text() === label)
  expect(button, label).toBeDefined()
  await button!.trigger('click')
  await flushPromises()
}

afterEach(() => vi.unstubAllGlobals())

it('keeps the last readable pages and links to evidence and flagged pages after a failed sync', async () => {
  const { hub, list } = await open([json(reading)])
  expect(hub.to('GET', endpoint).map((one) => one.query)).toEqual([{ team: 'ops' }])
  const sources = list.get('[aria-label="Connected sources"]')
  expect(sources.text()).toContain('tickets')
  expect(sources.text()).toContain('Tracker')
  expect(sources.text()).toContain('Every 30 minutes')
  expect(sources.text()).toContain(`Last success: ${dateTime(source.last_success)}`)
  expect(sources.text()).toContain('Last update failed')
  expect(list.text()).not.toContain('Disconnect')
  expect(list.text()).not.toContain('Connect source')
  const pages = list.get('[aria-label="Source pages"]')
  expect(pages.text()).toContain(page.title)
  expect(pages.text()).toContain(page.version)
  expect(pages.text()).toContain(page.body)
  expect(pages.find('img, textarea, input, button').exists()).toBe(false)
  expect(pages.get('a').attributes('href')).toBe(page.url)
  const checks = list.get('[aria-label="Page checks"]')
  expect(checks.get('a[href="/app/wiki/wiki-1"]').text()).toBe('Roadmap')
  expect(checks.text()).toContain('Broken link')
  expect(checks.text()).toContain('Missing citation')
  expect(checks.text()).toContain('Stale')
  list.unmount()
})

it('lists sources and links to scoped page checks on the team wiki', async () => {
  const { hub, list } = await open([json(reading)], [ended], { team: 'ops' })
  try {
    expect(hub.to('GET', endpoint).map((one) => one.query)).toEqual([{ team: 'ops' }])
    expect(list.get('[aria-label="Connected sources"]').text()).toContain(source.server)
    expect(list.get('a[href="/app/teams/ops/wiki/wiki-1"]').text()).toBe('Roadmap')
  } finally {
    list.unmount()
  }
})

it('reloads the selected legacy wiki after a sharing change', async () => {
  const { hub, list } = await open([json(reading)], [ended], {
    routes: {
      'GET /api/v1/wiki/sharing': [
        json({
          teams: [],
          links: [{ page: 'plan', team: 'ops', project: 'release', review: false, facts: [] }],
        }),
        json({ teams: [], links: [] }),
      ],
      'PUT /api/v1/wiki/sharing': [ended],
    },
  })
  try {
    const reads = () => hub.to('GET', '/api/v1/wiki/pages').map((one) => one.query)
    const before = reads().length
    expect(reads().at(-1)).toEqual({ team: 'ops' })
    await press(list, 'Unlink')
    expect(reads().slice(before)).toEqual([{ team: 'ops' }])
  } finally {
    list.unmount()
  }
})

it('translates source status and checks in place without changing the evidence or cursor', async () => {
  const { list, hub } = await open([
    json({
      ...reading,
      next: 91,
      sources: [
        { ...source, minutes: 21 },
        { ...source, kind: 'document', minutes: 22, last_success: '' },
        { ...source, kind: 'repository', minutes: 25 },
      ],
    }),
    json({ ...reading, sources: [], pages: [], checks: [] }),
  ])
  const { locale } = useNuxtApp().$i18n
  const previous = locale.value
  try {
    expect(list.get('[aria-label="Connected sources"]').text()).toContain('Every 21 minutes')
    expect(list.get('[aria-label="Source pages"] a').text()).toBe('Open original')
    locale.value = 'ru'
    await flushPromises()
    expect(list.text()).toContain('Источники команды')
    const sources = list.get('[aria-label="Подключённые источники"]').text()
    expect(sources).toContain('tickets · Трекер')
    expect(sources).toContain('Каждую 21 минуту')
    expect(sources).toContain('Документ')
    expect(sources).toContain('Каждые 22 минуты')
    expect(sources).toContain('Репозиторий')
    expect(sources).toContain('Каждые 25 минут')
    expect(sources).toContain(`Последнее успешное обновление: ${dateTime(source.last_success)}`)
    expect(sources).toContain('Успешных обновлений ещё не было')
    expect(sources).toContain('Последнее обновление не удалось')
    const pages = list.get('[aria-label="Страницы источников"]')
    expect(pages.text()).toContain('Версия r3')
    expect(pages.text()).toContain(page.title)
    expect(pages.text()).toContain(page.body)
    expect(pages.get('a').text()).toBe('Открыть оригинал')
    expect(pages.get('a').attributes('href')).toBe(page.url)
    const checks = list.get('[aria-label="Проверки страниц"]')
    expect(checks.get('a').text()).toBe('Roadmap')
    expect(checks.text()).toContain('Неработающая ссылка · Нет ссылки на источник · Устарела')
    expect(hub.to('GET', endpoint)).toHaveLength(1)
    await press(list, 'Следующие страницы')
    expect(hub.to('GET', endpoint).at(-1)?.query).toEqual({ team: 'ops', after: '91' })
    expect(list.text()).toContain('Нет доступных вам источников.')
  } finally {
    locale.value = previous
    list.unmount()
  }
})

it('never links unsafe source URLs or reveals credentials', async () => {
  const pages = [
    'javascript:alert(1)',
    'data:text/html,hello',
    'http://tracker.example/items/42',
    'https://user:secret@example.com/',
    '//example.com',
    '/app/wiki',
  ].map((url) => ({ ...page, url }))
  const { list } = await open([json({ ...reading, pages })])
  const shown = list.get('[aria-label="Source pages"]')
  expect(shown.text()).toContain(page.title)
  expect(shown.find('a').exists()).toBe(false)
  expect(shown.text()).not.toContain('secret')
  list.unmount()
})

it('uses the hub cursor and drops prior pages on a new read, including loss of access', async () => {
  const { list, hub } = await open([
    json({ ...reading, next: 91 }),
    json({ ...reading, pages: [{ ...page, title: 'Build report' }] }),
    refused('unknown_team', 404),
  ])
  await press(list, 'Next pages')
  expect(hub.to('GET', endpoint).at(-1)?.query).toEqual({ team: 'ops', after: '91' })
  expect(list.text()).toContain('Build report')
  expect(list.text()).not.toContain(page.title)
  expect(list.text()).not.toContain('Next pages')
  await press(list, 'Refresh sources')
  expect(hub.to('GET', endpoint).at(-1)?.query).toEqual({ team: 'ops' })
  expect(list.text()).toContain('Could not load sources')
  expect(list.text()).not.toContain('Build report')
  expect(list.text()).not.toContain(source.server)
  expect(list.text()).not.toContain('Roadmap')
  list.unmount()
})

const lead = { may_manage: true, sources: [], pages: [], checks: [], next: 0 }
const repo = { server: 'code', kind: 'repository', minutes: 5, last_success: '', error: '' }

it('keeps a source schedule across languages and translates both refusal and reload failure', async () => {
  const { list, hub } = await open(
    [json({ ...lead, sources: [repo] }), refused('try_again', 503)],
    [refused('invalid_source', 422)],
  )
  const { locale } = useNuxtApp().$i18n
  const previous = locale.value
  try {
    await press(list, 'Change schedule')
    const form = list.get('form[aria-label="Source schedule"]')
    await form.get('input[type="number"]').setValue('42')
    expect(form.text()).toContain('Save schedule')
    locale.value = 'ru'
    await flushPromises()
    const schedule = list.get('form[aria-label="Расписание обновления источника"]')
    expect(schedule.text()).toContain('Сервер MCP')
    expect(schedule.text()).toContain('Тип источника')
    expect(schedule.text()).toContain('Репозиторий')
    expect(schedule.text()).toContain('Интервал обновления в минутах (5–1440)')
    expect(schedule.get('[role="combobox"]').text()).toBe('code')
    expect(schedule.get<HTMLInputElement>('input[type="number"]').element.value).toBe('42')
    expect(schedule.get('button[type="submit"]').text()).toBe('Сохранить расписание')
    await press(list, 'Отключить')
    expect(list.text()).toContain('удалить его страницы из вики')
    await press(list, 'Отмена')
    expect(hub.to('PUT', endpoint)).toEqual([])
    await schedule.trigger('submit')
    await flushPromises()
    expect(hub.to('PUT', endpoint).map((one) => one.body)).toEqual([
      { team: 'ops', server: 'code', kind: 'repository', minutes: 42 },
    ])
    expect(list.text()).toContain(
      'Проверьте тип источника, подключение к серверу и расписание обновлений.',
    )
    expect(list.text()).toContain(
      'Не удалось загрузить источники. Сейчас хаб не может выполнить запрос.',
    )
    locale.value = 'en'
    await flushPromises()
    expect(list.text()).toContain(
      'Check the source type, your connection to the server and the update schedule.',
    )
    expect(list.text()).toContain('Could not load sources. The hub cannot do this right now.')
    expect(hub.to('GET', endpoint)).toHaveLength(2)
  } finally {
    locale.value = previous
    list.unmount()
  }
})

it('connects a signed-in MCP server by name and changes its schedule within bounds', async () => {
  const { hub, list } = await open([
    json(lead),
    json({ ...lead, sources: [repo] }),
    json({ ...lead, sources: [{ ...repo, minutes: 1440 }] }),
  ])
  const form = () => list.get('form[aria-label="Source schedule"]')
  const minutes = () => form().get('input[type="number"]')
  const changes = () => hub.to('PUT', endpoint)
  expect(list.text()).toContain('Connect source')
  expect(form().get('[role="combobox"]').text()).toBe('code')
  await form().get('[role="radio"][value="repository"]').trigger('click')
  for (const value of ['0', '4', '5.5', '1441']) {
    await minutes().setValue(value)
    await form().trigger('submit')
    await flushPromises()
    expect(changes()).toEqual([])
  }
  await minutes().setValue('5')
  await form().trigger('submit')
  await flushPromises()
  const connection = { team: 'ops', server: 'code', kind: 'repository' }
  expect(changes()[0]?.body).toEqual({ ...connection, minutes: 5 })
  expect(changes()[0]?.headers.get('x-form-key')).toBe('key')
  expect(list.get('[aria-label="Connected sources"]').text()).toContain('Last success: Never')

  await press(list, 'Change schedule')
  await minutes().setValue('1440')
  await form().trigger('submit')
  await flushPromises()
  expect(changes()[1]?.body).toEqual({ ...connection, minutes: 1440 })
  expect(list.get('[aria-label="Connected sources"]').text()).toContain('Every 1440 minutes')
  list.unmount()
})

it('shows the saved interval when the selected server already has a source of that kind', async () => {
  const tracker = { ...repo, kind: 'tracker', minutes: 45 }
  const { list, hub } = await open([json({ ...lead, sources: [tracker, repo] })])
  const form = list.get('form[aria-label="Source schedule"]')
  const input = form.get<HTMLInputElement>('input[type="number"]')
  expect(input.element.value).toBe('45')
  await form.get('[role="radio"][value="repository"]').trigger('click')
  expect(input.element.value).toBe('5')
  await form.trigger('submit')
  await flushPromises()
  expect(hub.to('PUT', endpoint)).toEqual([])
  list.unmount()
})

it('asks before removing a projection, then rereads the result even after a refused change', async () => {
  const connected = json({ ...reading, may_manage: true })
  const { list, hub } = await open(
    [connected, connected, json(lead)],
    [refused('invalid_source', 422), ended],
  )
  await press(list, 'Disconnect')
  expect(list.text()).toContain('remove its pages')
  await press(list, 'Cancel')
  expect(hub.to('PUT', endpoint)).toEqual([])
  await press(list, 'Disconnect')
  await press(list, 'Disconnect source')
  expect(list.text()).toContain('Check the source type')
  expect(list.text()).toContain(page.title)
  await press(list, 'Disconnect')
  await press(list, 'Disconnect source')
  expect(list.text()).not.toContain('Check the source type')
  expect(list.text()).not.toContain(page.title)
  expect(list.text()).not.toContain(source.server)
  const remove = { team: 'ops', server: source.server, kind: source.kind, minutes: 0 }
  expect(hub.to('PUT', endpoint).map((one) => one.body)).toEqual([remove, remove])
  list.unmount()
})

it('discards late replies and management controls after switching wikis', async () => {
  const late = Promise.withResolvers<Response>()
  const { list, hub } = await open([
    () => late.promise,
    json({ ...reading, sources: [repo], pages: [], checks: [] }),
  ])
  const tabs = list.getComponent({ name: 'UTabs' })
  tabs.vm.$emit('update:modelValue', 'app')
  await flushPromises()
  expect(list.get('[aria-label="Connected sources"]').text()).toContain('code')
  late.resolve(json({ ...reading, may_manage: true })())
  await flushPromises()
  expect(list.text()).not.toContain(page.title)
  expect(list.text()).not.toContain('Roadmap')
  expect(list.text()).not.toContain('Disconnect')
  expect(hub.to('GET', '/api/v1/connections')).toEqual([])
  tabs.vm.$emit('update:modelValue', tabs.props('items')[0].value)
  await flushPromises()
  expect(list.text()).not.toContain('Team sources')
  expect(hub.to('GET', endpoint).map((one) => one.query)).toEqual([
    { team: 'ops' },
    { team: 'app' },
  ])
  list.unmount()
})
