import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import App from '~/app.vue'
import PeoplePage from '~/pages/people.vue'
import SignInPage from '~/pages/sign-in.vue'
import { useSessionStore } from '~/stores/session'
import type { SignInSettings } from '~/utils/signInSettings'
import { hubStandIn, json, refused } from '../hubStandIn'

const partner: SignInSettings['providers'][number] = {
  name: 'partner',
  label: 'Partner company',
  issuer: 'https://partner.example',
  client_id: 'hub',
  scopes: 'offline_access',
  params: '',
  required_claim: '',
  admits_everybody: false,
  enabled: true,
  revision: 3,
  state: 'ready',
  field: null,
}
const found: SignInSettings = {
  issuer: 'https://login.example',
  callback: 'https://hub.example/auth/callback',
  vault: true,
  providers: [partner],
  directory: {
    on: false,
    claim: 'sub',
    role_groups: [],
    allowed_groups: [],
    revision: null,
    configured_keys: 0,
    keys: [],
  },
}

type Answer = () => Response

async function open(more: Record<string, Answer[]> = {}, administrator = true) {
  const hub = hubStandIn({
    'GET /api/v1/me': [
      json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1', administrator }),
    ],
    'GET /api/v1/sign-in-settings': [json(found)],
    ...more,
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  const page = await mountSuspended(SignInPage)
  await flushPromises()
  return { hub, page }
}

async function press(page: VueWrapper, label: string) {
  const named = page.find(`button[aria-label="${label}"]`)
  const button = named.exists()
    ? named
    : page.findAll('button').find((one) => one.text() === label)!
  await button.trigger('click')
  await flushPromises()
}

const path = '/api/v1/sign-in-providers/partner'

afterEach(() => vi.unstubAllGlobals())

describe('the page of sign-in', () => {
  it('shows somebody without the role nothing and asks for nothing', async () => {
    const { hub, page } = await open({}, false)
    expect(page.text()).toContain('Only an administrator')
    expect(hub.to('GET', '/api/v1/sign-in-settings')).toHaveLength(0)
  })

  it('adds a provider', async () => {
    const { hub, page } = await open({
      'GET /api/v1/sign-in-settings': [json({ ...found, providers: [] }), json(found)],
      [`PUT ${path}`]: [json({ revision: 1 })],
    })
    await press(page, 'Add a provider')
    await page.get('input[name="name"]').setValue('partner')
    await page.get('input[name="issuer"]').setValue('https://partner.example')
    await page.get('input[name="label"]').setValue('Partner company')
    await page.get('input[name="client-id"]').setValue('hub')
    await page.get('input[name="client-secret"]').setValue('s-1')
    await page.get('form').trigger('submit')
    await flushPromises()
    expect(hub.to('PUT', path)[0]!.body).toEqual({
      label: 'Partner company',
      issuer: 'https://partner.example',
      client_id: 'hub',
      client_secret: 's-1',
      scopes: 'offline_access',
      params: '',
      required_claim: '',
      admits_everybody: false,
      enabled: true,
      revision: null,
    })
    expect(page.text()).toContain('Partner company')
    expect(page.text()).toContain('new people wait for an administrator')
  })

  it('has a name pattern that a browser can read', async () => {
    const { page } = await open()
    await press(page, 'Add a provider')
    // A browser reads it with the `v` flag and ignores one that it cannot read.
    const pattern = page.get('input[name="name"]').attributes('pattern')
    const name = new RegExp(`^(?:${pattern})$`, 'v')
    expect(name.test('partner-2')).toBe(true)
    expect(name.test('Our Partner')).toBe(false)
  })

  it('keeps the secret in a change and names a wrong field', async () => {
    const { hub, page } = await open({
      [`PUT ${path}`]: [
        json({ error: 'invalid', field: 'required_claim' }, 422),
        json({ revision: 4 }),
      ],
    })
    await press(page, 'Change Partner company')
    const form = page.get('form')
    await form.trigger('submit')
    await flushPromises()
    expect(form.text()).toContain('Required claim')
    expect(form.get('[role="alert"]').text()).toContain('Required claim')
    await form.trigger('submit')
    await flushPromises()
    expect(hub.to('PUT', path)[1]!.body).toMatchObject({ client_secret: null, revision: 3 })
  })

  it('removes a provider after a question and says why it may not', async () => {
    const { page } = await open({ [`DELETE ${path}`]: [refused('shuts_you_out', 409)] })
    await press(page, 'Remove Partner company')
    expect(page.text()).toContain('Its people are signed out')
    await press(page, 'Remove the provider')
    expect(page.text()).toContain('This would shut you out yourself')
  })

  it('shows a key of the directory once and saves its settings by lines', async () => {
    const key = { id: '0123456789abcdef', created_at: '2026-12-31T10:00:00Z' }
    const { hub, page } = await open({
      'GET /api/v1/sign-in-settings': [
        json(found),
        json({ ...found, directory: { ...found.directory, on: true, keys: [key] } }),
      ],
      'POST /api/v1/directory-keys': [json({ id: key.id, key: 'directory_abc' }, 201)],
      'PUT /api/v1/directory-settings': [json({}, 200)],
    })
    await press(page, 'Make a key')
    expect(page.text()).toContain('It is not shown again')
    const values = page.findAll('input').map((input) => input.element.value)
    expect(values).toContain('directory_abc')
    await page.get('textarea[name="allowed-groups"]').setValue(' Staff \n\nPartners')
    await page.get('textarea[name="role-groups"]').setValue('Ops=company:operator')
    await page.get('form').trigger('submit')
    await flushPromises()
    expect(hub.to('PUT', '/api/v1/directory-settings')[0]!.body).toEqual({
      settings: {
        claim: 'sub',
        role_groups: ['Ops=company:operator'],
        allowed_groups: ['Staff', 'Partners'],
      },
      revision: null,
    })
    expect(page.text()).toContain('Saved.')
  })
})

describe('the form of the directory', () => {
  const typed = (page: VueWrapper, name: string) =>
    page.get<HTMLTextAreaElement>(`textarea[name="${name}"]`).element.value
  const directory = { ...found.directory, on: true }

  it('keeps what was typed while a key is made, and takes other settings in', async () => {
    const key = { id: '0123456789abcdef', created_at: '2026-12-31T10:00:00Z' }
    const { page } = await open({
      'GET /api/v1/sign-in-settings': [
        json(found),
        json({ ...found, directory: { ...directory, keys: [key] } }),
        json({ ...found, directory: { ...directory, revision: 7, allowed_groups: ['staff'] } }),
      ],
      'POST /api/v1/directory-keys': [json({ id: key.id, key: 'directory_abc' }, 201)],
      'PUT /api/v1/directory-settings': [json({}, 200)],
    })
    await page.get('textarea[name="allowed-groups"]').setValue(' Staff ')
    await press(page, 'Make a key')
    expect(page.text()).toContain('It is not shown again')
    expect(typed(page, 'allowed-groups')).toBe(' Staff ')
    await page.get('form').trigger('submit')
    await flushPromises()
    expect(typed(page, 'allowed-groups')).toBe('staff')
  })
})

describe('the choice of a provider', () => {
  const ways = {
    kind: 'company',
    path: '/login/company?to=app',
    terminal_path: '/login/terminal',
    others: [
      {
        label: 'Partner company',
        path: '/login/company?to=app&provider=partner',
        terminal_path: '/login/terminal?provider=partner',
      },
    ],
  }

  it.each([
    ['/', ['/login/company?to=app', '/login/company?to=app&provider=partner']],
    ['/?signin=terminal', ['/login/terminal?provider=', '/login/terminal?provider=partner']],
  ])('offers every provider at %s', async (route, links) => {
    const hub = hubStandIn({
      'GET /api/v1/me': [refused('unauthorized', 401)],
      'GET /api/v1/sign-in': [json(ways)],
    })
    vi.stubGlobal('fetch', hub.fetch)
    const app = await mountSuspended(App, { route })
    await vi.waitFor(() => expect(app.text()).toContain('Partner company'))
    const shown = app.findAll('a').map((link) => link.attributes('href'))
    expect(shown.filter((link) => link?.startsWith('/login'))).toEqual(links)
    app.unmount()
  })

  it('asks for a terminal also when somebody is signed in', async () => {
    const hub = hubStandIn({
      'GET /api/v1/me': [json({ person: { id: 'ada', name: 'Ada' }, form_key: 'key' })],
      'GET /api/v1/sign-in': [json(ways)],
    })
    vi.stubGlobal('fetch', hub.fetch)
    const app = await mountSuspended(App, { route: '/?signin=terminal' })
    await vi.waitFor(() => expect(app.text()).toContain('Choose your account'))
    expect(hub.to('GET', '/api/v1/me')).toHaveLength(0)
    app.unmount()
  })
})

describe('the people of several providers', () => {
  const person = (id: string, issuer: string) => ({
    id,
    issuer,
    name: 'Ada',
    subject: 'ada',
    access: 'waiting',
    administrator: false,
    operator: false,
    auditor: false,
    first_seen_at: '2026-12-31T10:00:00Z',
  })

  it.each([
    ['https://login.example', 0],
    ['https://partner.example', 1],
  ])('are told apart by their provider (%s)', async (issuer, shown) => {
    const people = [person('one', 'https://login.example'), person('two', issuer)]
    const hub = hubStandIn({
      'GET /api/v1/me': [
        json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1', administrator: true }),
      ],
      'GET /api/v1/people': [json({ people })],
    })
    vi.stubGlobal('fetch', hub.fetch)
    await useSessionStore().load()
    const page = await mountSuspended(PeoplePage)
    await vi.waitFor(() => expect(page.text()).toContain('Ada'))
    expect(page.text().split('https://login.example').length - 1).toBe(shown)
    expect(page.text().split('https://partner.example').length - 1).toBe(shown)
  })
})
