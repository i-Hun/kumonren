import { mountSuspended } from '@nuxt/test-utils/runtime'
import { enableAutoUnmount, flushPromises } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import KeysPage from '~/pages/keys.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, refused } from '../hubStandIn'

const nightly = {
  id: 'k1',
  name: 'Nightly',
  owner: 'person/p1',
  owner_name: 'Ann',
  team: null,
  agent: 'company/reporter',
  created_at: '2027-01-01T00:00:00Z',
  expires_at: '2027-04-01T00:00:00Z',
  used_at: null,
  state: 'works',
  limit_micro: 5_000_000,
  used_micro: 120_000,
}

type Answer = () => Response

/** A hub with these answers to a new key, where Ann is signed in. */
async function hub(
  made: Answer[],
  away = true,
  managed: object[] = [],
  more: Record<string, Answer[]> = {},
) {
  const list = {
    works_while_away: away,
    keys: [nightly],
    makes_team_keys: managed.length > 0,
    reviewed: [],
  }
  const standIn = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1' })],
    'GET /api/v1/keys': [json({ ...list, managed })],
    'GET /api/v1/written-agents': [json({ agents: [] })],
    'POST /api/v1/keys': made,
    'POST /api/v1/teams/ops/keys': made,
    'PUT /api/v1/keys/k1': [nothing],
    'DELETE /api/v1/keys/k1': [nothing],
    'DELETE /api/v1/keys/k4': [nothing],
    ...more,
  })
  vi.stubGlobal('fetch', standIn.fetch)
  await useSessionStore().load()
  return () => standIn.asked.filter((one) => one.method !== 'GET')
}

const nothing = () => new Response(null, { status: 204 })

const secret = json({ id: 'k2', secret: 'shown-once', expires_at: nightly.expires_at })

const russianProfile = {
  'GET /api/v1/me': [
    json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1', language: 'ru' }),
  ],
}

async function open() {
  const page = await mountSuspended(KeysPage)
  await vi.waitFor(() => expect(page.text()).toContain('Nightly'))
  return page
}

enableAutoUnmount(afterEach)
afterEach(() => vi.unstubAllGlobals())

describe('keys', () => {
  it('shows an auditor the keys of others without a way to change them', async () => {
    const other = { ...nightly, id: 'k9', name: 'Theirs', owner: 'person/p9', owner_name: 'Zoe' }
    await hub([secret], true, [], {
      'GET /api/v1/keys': [
        json({
          works_while_away: true,
          keys: [nightly],
          makes_team_keys: false,
          managed: [],
          reviewed: [other],
        }),
      ],
    })
    const page = await open()
    expect(page.text()).toContain('Theirs')
    expect(page.find('button[aria-label="Revoke Nightly"]').exists()).toBe(true)
    expect(page.find('button[aria-label="Revoke Theirs"]').exists()).toBe(false)
    expect(page.find('button[aria-label*="Theirs"]').exists()).toBe(false)
  })

  it('shows what a key asks and what it spent', async () => {
    await hub([secret])
    const page = await open()
    expect(page.text()).toContain('Asks company/reporter.')
    expect(page.text()).toContain('Spent $0.12 of $5.00.')
    expect(page.text()).toContain('Never used.')
    expect(page.find('a[href$="/background"]').exists()).toBe(false)
  })

  it('offers only invokable agents for a key and cannot reuse a refused selection', async () => {
    const reporter = {
      agent: nightly.agent,
      scope: 'company',
      name: 'reporter',
      description: '',
      may_invoke: true,
      may_edit: false,
    }
    const hidden = {
      ...reporter,
      name: 'private',
      agent: 'company/private',
      may_invoke: false,
      may_edit: true,
    }
    const changes = await hub([refused('unknown_agent', 404), secret], true, [], {
      'GET /api/v1/written-agents': [
        json({ agents: [reporter, hidden] }),
        json({ agents: [hidden] }),
      ],
    })
    const page = await open()
    await page.get('input[placeholder="Nightly report"]').setValue('Alerts')
    const select = page.getComponent({ name: 'USelect' })
    expect(select.props('items')).toEqual([
      { label: 'No written agent', value: 'none' },
      { label: nightly.agent, value: nightly.agent },
    ])
    select.vm.$emit('update:modelValue', nightly.agent)
    const form = page.findAll('form').at(-1)!
    const { locale } = useNuxtApp().$i18n
    try {
      locale.value = 'ru'
      await flushPromises()
      expect(page.get('[aria-label="Пользовательский агент"]').text()).toContain(nightly.agent)
      expect(select.props('items')).toEqual([
        { label: 'Без пользовательского агента', value: 'none' },
        { label: nightly.agent, value: nightly.agent },
      ])
      await form.trigger('submit')
      await flushPromises()
      expect(changes()[0]?.body).toMatchObject({ agent: nightly.agent })
      expect(page.text()).toContain('Такого агента нет или он вам недоступен.')
      expect(select.props('placeholder')).toBe('Выберите другого агента')
    } finally {
      locale.value = 'en'
      await flushPromises()
    }
    expect(page.text()).toContain('There is no such agent')
    expect(select.props('placeholder')).toBe('Choose another agent')
    await form.trigger('submit')
    await flushPromises()
    expect(changes()).toHaveLength(1)
    expect(page.find('input[aria-label="Secret of the key"]').exists()).toBe(false)
  })

  it('makes a key and shows its secret', async () => {
    const changes = await hub([secret])
    const page = await open()
    await page.get('input[placeholder="Nightly report"]').setValue('Alerts')
    await page.get('input[placeholder="ops"]').setValue('ops')
    const form = page.findAll('form').at(-1)!
    await form.findAll('input').at(-1)!.setValue('5.000001')
    await form.trigger('submit')

    const shown = 'input[aria-label="Secret of the key"]'
    await vi.waitFor(() => expect(page.find(shown).exists()).toBe(true))
    expect((page.get(shown).element as HTMLInputElement).value).toBe('shown-once')
    expect(page.text()).toContain('/api/v1/teams/ops/sessions/first/messages')
    expect(changes()).toHaveLength(1)
    expect(changes()[0]).toMatchObject({ method: 'POST', path: '/api/v1/keys' })
    expect(changes()[0]!.headers.get('x-form-key')).toBe('key-1')
    expect(changes()[0]!.body).toEqual({
      name: 'Alerts',
      team: 'ops',
      agent: null,
      days: 90,
      limit_micro: 5_000_001,
    })
  })

  it('creates a key with a Russian limit of one microdollar', async () => {
    const changes = await hub([secret], true, [], russianProfile)
    const page = await open()
    await page.get('input[placeholder="Ночной отчёт"]').setValue('Alerts')
    const create = page.findAll('form').at(-1)!
    const limit = create.findAll('input').at(-1)!
    await limit.setValue('0.000001')
    const make = create.get('button[type="submit"]')
    expect(make.attributes('disabled')).toBeUndefined()
    await limit.setValue('0,0000009')
    expect(make.attributes('disabled')).toBeDefined()
    await limit.setValue('0,000001')
    expect(make.attributes('disabled')).toBeUndefined()
    await create.trigger('submit')
    await vi.waitFor(() =>
      expect(changes()[0]).toMatchObject({
        method: 'POST',
        path: '/api/v1/keys',
        body: { name: 'Alerts', limit_micro: 1 },
      }),
    )
  })

  it('keeps a Russian limit when switching to English while editing a key', async () => {
    const changes = await hub([secret], true, [], {
      ...russianProfile,
      'PUT /api/v1/me/language': [nothing],
    })
    const page = await open()
    await page.get('button[aria-label="Изменить лимит ключа Nightly"]').trigger('click')
    const input = page.get('input[aria-label="Новый лимит в долларах"]')
    await input.setValue('3.000001')
    await input.setValue('3,000001')
    await useSessionStore().chooseLanguage('en')
    const edit = page.get('li form')
    const field = edit.get('input[aria-label="New limit in dollars"]')
    expect((field.element as HTMLInputElement).value).toBe('3,000001')
    expect(edit.get('button[type="submit"]').attributes('disabled')).toBeUndefined()
    await edit.trigger('submit')
    await vi.waitFor(() =>
      expect(changes().at(-1)).toMatchObject({
        method: 'PUT',
        path: '/api/v1/keys/k1',
        body: { limit_micro: 3_000_001 },
      }),
    )
  })

  it('sends a try without an answer again as the same request', async () => {
    const changes = await hub([refused('try_again', 503), secret])
    const page = await open()
    const form = page.findAll('form').at(-1)!
    await page.get('input[placeholder="Nightly report"]').setValue('Alerts')
    await form.trigger('submit')
    await vi.waitFor(() => expect(page.get('[role="alert"]').text()).toContain('Try again'))
    await vi.waitFor(() =>
      expect(
        page.get('button[aria-label="Revoke Nightly"]').attributes('disabled'),
      ).toBeUndefined(),
    )
    await form.trigger('submit')
    await vi.waitFor(() => expect(page.text()).toContain('Copy the key now'))
    expect(changes()).toHaveLength(2)
    expect(changes()[0]!.headers.get('idempotency-key')).toBeTruthy()
    expect(changes()[1]!.headers.get('idempotency-key')).toBe(
      changes()[0]!.headers.get('idempotency-key'),
    )
  })

  it('revokes a key only after a second word', async () => {
    const changes = await hub([secret])
    const page = await open()
    await page.get('button[aria-label="Revoke Nightly"]').trigger('click')
    expect(changes()).toEqual([])
    const sure = page.findAll('button').find((button) => button.text() === 'Revoke for good')
    await sure!.trigger('click')
    await vi.waitFor(() =>
      expect(changes()[0]).toMatchObject({ method: 'DELETE', path: '/api/v1/keys/k1' }),
    )
  })

  it('changes the limit', async () => {
    const changes = await hub([secret])
    const page = await open()
    await page.get('button[aria-label="Change the limit of Nightly"]').trigger('click')
    await page.get('input[aria-label="New limit in dollars"]').setValue('0.5')
    await page.findAll('form')[0]!.trigger('submit')
    await vi.waitFor(() => expect(changes()[0]!.body).toEqual({ limit_micro: 500_000 }))
    expect(changes()[0]).toMatchObject({ method: 'PUT', path: '/api/v1/keys/k1' })
  })

  it('makes and ends keys of teams for an administrator', async () => {
    const alerts = { ...nightly, id: 'k3', name: 'Alerts', owner: 'team/ops', owner_name: 'ops' }
    const report = { ...nightly, id: 'k4', name: 'Report', owner: 'person/p2', owner_name: 'Bo' }
    const changes = await hub([secret], true, [{ ...alerts, team: 'ops', agent: null }, report])
    const page = await open()
    expect(page.text()).toContain('Belongs to team ops. Asks the agent of team ops.')
    expect(page.text()).toContain('Belongs to Bo.')
    // The limit of another person is theirs.
    expect(page.find('button[aria-label="Change the limit of Alerts"]').exists()).toBe(true)
    expect(page.find('button[aria-label="Change the limit of Report"]').exists()).toBe(false)

    await page.get('input[placeholder="Nightly report"]').setValue('Pager')
    await page.get('input[placeholder="ops"]').setValue('ops')
    await page.get('button[role="checkbox"]').trigger('click')
    await page.findAll('form').at(-1)!.trigger('submit')
    await vi.waitFor(() =>
      expect(changes()[0]).toMatchObject({ method: 'POST', path: '/api/v1/teams/ops/keys' }),
    )
    expect(changes()[0]!.body).toEqual({
      name: 'Pager',
      agent: null,
      days: 90,
      limit_micro: 5_000_000,
    })

    await vi.waitFor(() =>
      expect(page.get('button[aria-label="Revoke Report"]').attributes('disabled')).toBeUndefined(),
    )
    await page.get('button[aria-label="Revoke Report"]').trigger('click')
    const sure = page.findAll('button').find((button) => button.text() === 'Revoke for good')
    await sure!.trigger('click')
    await vi.waitFor(() =>
      expect(changes()[1]).toMatchObject({ method: 'DELETE', path: '/api/v1/keys/k4' }),
    )
  })

  it('shows nobody else a way to make a key of a team', async () => {
    await hub([secret])
    const page = await open()
    expect(page.find('button[role="checkbox"]').exists()).toBe(false)
    expect(page.text()).not.toContain('Keys that you manage')
  })

  /** The notifications of Nightly, where the hub answers a new address so. */
  async function openNotifications(set: Answer) {
    const path = '/api/v1/keys/k1/notifications'
    const failing_since = '2027-01-02T00:00:00Z'
    const changes = await hub([secret], true, [{ ...nightly, id: 'k4', name: 'Report' }], {
      [`GET ${path}`]: [json({ url: 'https://hooks.example.com/in', failing_since })],
      [`PUT ${path}`]: [set],
      [`DELETE ${path}`]: [nothing],
    })
    const page = await open()
    // The address of another person is theirs.
    expect(page.find('button[aria-label="Notifications of Report"]').exists()).toBe(false)
    await page.get('button[aria-label="Notifications of Nightly"]').trigger('click')
    const address = 'input[aria-label="Address for Nightly"]'
    await vi.waitFor(() =>
      expect((page.get(address).element as HTMLInputElement).value).toContain('/in'),
    )
    return { page, address, path, changes }
  }

  it('sets where the program hears of its turns', async () => {
    const { page, address, path, changes } = await openNotifications(json({ secret: 'whsec_once' }))
    expect(page.get('[role="status"]').text()).toContain('Nothing has arrived there since')
    await page.get(address).setValue(' https://hooks.example.com/new ')
    await page.findAll('form')[0]!.trigger('submit')
    const shown = 'input[aria-label="Secret of the signatures"]'
    await vi.waitFor(() => expect(page.find(shown).exists()).toBe(true))
    expect((page.get(shown).element as HTMLInputElement).value).toBe('whsec_once')
    expect(changes()).toHaveLength(1)
    const body = { url: 'https://hooks.example.com/new' }
    expect(changes()[0]).toMatchObject({ method: 'PUT', path, body })
  })

  it('says why an address was not taken', async () => {
    const { page } = await openNotifications(refused('host_not_listed', 422))
    await page.findAll('form')[0]!.trigger('submit')
    await vi.waitFor(() =>
      expect(page.get('[role="alert"]').text()).toBe('The operator has not allowed this host.'),
    )
    expect(page.find('input[aria-label="Secret of the signatures"]').exists()).toBe(false)
  })

  it('switches the notifications off', async () => {
    const { page, path, changes } = await openNotifications(nothing)
    const off = page.findAll('button').find((button) => button.text() === 'Switch off')
    await off!.trigger('click')
    await vi.waitFor(() => expect(changes()[0]).toMatchObject({ method: 'DELETE', path }))
  })

  it('sets one address for all conversations of the person', async () => {
    const changes = await hub([secret], true, [], {
      'GET /api/v1/notifications': [json({ url: null, failing_since: null, notifications: [] })],
      'PUT /api/v1/notifications': [json({ secret: 'whsec_mine' })],
    })
    const page = await open()
    const address = page.get('input[aria-label="Address for your conversations"]')
    await address.setValue('https://hooks.example.com/me')
    await address.element.closest('form')!.dispatchEvent(new Event('submit'))
    const shown = 'input[aria-label="Secret of the signatures"]'
    await vi.waitFor(() => expect(page.find(shown).exists()).toBe(true))
    expect(changes()[0]).toMatchObject({ method: 'PUT', path: '/api/v1/notifications' })
  })

  it('says when keys stop with the browser', async () => {
    await hub([secret], false)
    const page = await open()
    expect(page.get('[role="status"]').text()).toContain('only while you are signed in')
    expect(page.find('a[href$="/background"]').exists()).toBe(true)
  })
})
