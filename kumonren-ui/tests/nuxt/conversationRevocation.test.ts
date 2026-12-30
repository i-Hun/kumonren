import { createPinia, setActivePinia } from 'pinia'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { useTeamProfiles } from '~/composables/useTeamProfiles'
import { useConversationsStore } from '~/stores/conversations'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, listed, page, refused } from '../hubStandIn'

const path = '/api/v1/sessions'
const profilesPath = '/api/v1/team-profiles'
const ops = { slug: 'ops', name: 'Ops', mark: 'users', may_edit: false }
const web = { ...ops, slug: 'web', name: 'Web' }
const denied = refused('unknown_team', 404)
const me = (id: string) => json({ person: { id, name: id }, form_key: id })
const opsPage = page([listed('Ops thread', { team: 'ops' })], 'older', [
  listed('Ops running', { team: 'ops', state: 'working' }),
])

beforeEach(() => setActivePinia(createPinia()))
afterEach(() => vi.unstubAllGlobals())

function start(routes: Parameters<typeof hubStandIn>[0]) {
  const hub = hubStandIn(routes)
  vi.stubGlobal('fetch', hub.fetch)
  const session = useSessionStore()
  session.$patch({ status: 'in', person: { id: 'ada', name: 'Ada' }, formKey: 'key' })
  return { hub, profiles: useTeamProfiles(), conversations: useConversationsStore(), session }
}

it.each([
  ['load', undefined],
  ['more', 'older'],
] as const)(
  'retires a revoked list after %s and drops the queued reading',
  async (read, cursor) => {
    const late = Promise.withResolvers<Response>()
    const staleProfiles = Promise.withResolvers<Response>()
    const recheck = Promise.withResolvers<Response>()
    const { hub, profiles, conversations } = start({
      [`GET ${profilesPath}`]: [
        json({ teams: [ops, web] }),
        () => staleProfiles.promise,
        () => recheck.promise,
      ],
      [`GET ${path}`]: [opsPage, () => late.promise, opsPage],
    })
    await profiles.load()
    await conversations.load('ops')
    const earlierProfiles = profiles.refresh()
    await vi.waitFor(() => expect(hub.to('GET', profilesPath)).toHaveLength(2))
    const reading = conversations[read]()
    const queued = conversations.load()
    late.resolve(denied())
    await Promise.all([reading, queued])
    staleProfiles.resolve(json({ teams: [ops, web] })())
    await earlierProfiles

    expect(conversations.entries).toBeNull()
    expect(conversations.active).toEqual([])
    expect(conversations.hasMore).toBe(false)
    expect(conversations.team).toBe('ops')
    expect(conversations.loading).toBe(false)
    expect(profiles.profiles.value).toEqual([web])
    expect(hub.to('GET', profilesPath)).toHaveLength(3)
    expect(hub.to('GET', path).map(({ query }) => [query.team, query.cursor])).toEqual([
      ['ops', undefined],
      ['ops', cursor],
    ])

    recheck.resolve(json({ teams: [web] })())
    await profiles.load()
  },
)

it.each(['another scope', 'another person'])(
  'ignores a denial that arrived after moving to %s',
  async (moved) => {
    const late = Promise.withResolvers<Response>()
    const { hub, profiles, conversations, session } = start({
      'GET /api/v1/me': [me('ada'), me('bob')],
      [`GET ${profilesPath}`]: [json({ teams: [ops, web] })],
      [`GET ${path}`]: [() => late.promise, page([listed('Current thread')])],
    })
    await session.load()
    await profiles.load()
    const old = conversations.load('ops')
    await vi.waitFor(() => expect(hub.to('GET', path)).toHaveLength(1))
    const changingPerson = moved === 'another person'
    if (changingPerson) {
      await session.load()
      await profiles.load()
    }
    const scope = changingPerson ? 'ops' : 'web'
    await conversations.load(scope)
    late.resolve(denied())
    await old

    expect(conversations.team).toBe(scope)
    expect(conversations.entries?.map(({ name }) => name)).toEqual(['Current thread'])
    expect(profiles.profiles.value).toEqual([ops, web])
    expect(hub.to('GET', profilesPath)).toHaveLength(changingPerson ? 2 : 1)
  },
)

it.each([
  { code: 'unknown_team', status: 503 },
  { code: 'unknown_session', status: 404 },
  { code: 'unauthorized', status: 401 },
])('does not treat $status $code as a revocation', async ({ code, status }) => {
  const { hub, profiles, conversations, session } = start({
    'GET /api/v1/sign-in': [json({ kind: 'token' })],
    [`GET ${profilesPath}`]: [json({ teams: [ops] })],
    [`GET ${path}`]: [opsPage, refused(code, status)],
  })
  await profiles.load()
  await conversations.load('ops')
  await conversations.refresh()

  expect(conversations.entries?.map(({ name }) => name)).toEqual(['Ops thread'])
  expect(hub.to('GET', profilesPath)).toHaveLength(1)
  expect(session.status).toBe(status === 401 ? 'out' : 'in')
  if (status !== 401) expect(profiles.profiles.value).toEqual([ops])
})
