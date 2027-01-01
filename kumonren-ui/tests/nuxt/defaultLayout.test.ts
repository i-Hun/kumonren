import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { useTeamProfiles } from '~/composables/useTeamProfiles'
import DefaultLayout from '~/layouts/default.vue'
import { useChatStore } from '~/stores/chat'
import { useConversationsStore } from '~/stores/conversations'
import { useSessionStore } from '~/stores/session'
import {
  conversation,
  done,
  ended,
  event,
  hubStandIn,
  json,
  listed,
  openStream,
  page,
  refused,
  turn,
} from '../hubStandIn'

afterEach(() => {
  useConversationsStore().forget()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

it('does not read the list while the person signs in again', async () => {
  const hub = hubStandIn({
    'GET /api/v1/sessions': [page([listed('one')]), refused('unauthorized', 401)],
    'GET /api/v1/sign-in': [json({ kind: 'token' })],
    'POST /api/v1/browser-session': [refused('unauthorized', 401)],
  })
  vi.stubGlobal('fetch', hub.fetch)
  const session = useSessionStore()
  session.$patch({ status: 'in', person: { id: 'ada', name: 'Ada' }, formKey: 'key-1' })
  const shown = await mountSuspended(DefaultLayout)
  await flushPromises()
  await session.expired()
  await session.signIn('wrong')
  vi.spyOn(document, 'visibilityState', 'get').mockReturnValue('visible')
  document.dispatchEvent(new Event('visibilitychange'))
  await flushPromises()

  expect(session.problem).toBe('This is not the token of this hub.')
  expect(hub.to('GET', '/api/v1/sessions')).toHaveLength(1)
  shown.unmount()
})

it('reads a team list only while membership is confirmed, without falling back to Personal', async () => {
  const visibility = vi.spyOn(document, 'visibilityState', 'get').mockReturnValue('hidden')
  const pending = Promise.withResolvers<Response>()
  const others = [{ slug: 'web', name: 'Web', mark: 'users', may_edit: false }]
  const ops = { slug: 'ops', name: 'Operations', mark: 'users', may_edit: false }
  const hub = hubStandIn({
    'GET /api/v1/team-profiles': [
      () => pending.promise,
      json({ teams: [...others, ops] }),
      json({ teams: others }),
    ],
    'GET /api/v1/sessions': [
      ({ query }) => page([listed(query.team === 'ops' ? 'Ops thread' : 'Personal thread')])(),
    ],
  })
  vi.stubGlobal('fetch', hub.fetch)
  useSessionStore().$patch({ status: 'in', person: { id: 'ada', name: 'Ada' }, formKey: 'key-1' })
  const shown = await mountSuspended(DefaultLayout, { route: '/' })
  const requests = () =>
    hub
      .to('GET', '/api/v1/sessions')
      .map(({ query, headers }) => [query.team, headers.get('x-unattended')])

  try {
    await flushPromises()
    expect(shown.text()).toContain('Personal thread')
    await useNuxtApp().$router.push('/teams/ops/members')
    await flushPromises()
    expect(shown.text()).not.toContain('Personal thread')
    expect(shown.find('form[role="search"]').exists()).toBe(false)

    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
    visibility.mockReturnValue('visible')
    document.dispatchEvent(new Event('visibilitychange'))
    await vi.advanceTimersByTimeAsync(30_000)
    expect(requests()).toEqual([[undefined, null]])

    pending.resolve(json({ teams: others })())
    await flushPromises()
    document.dispatchEvent(new Event('visibilitychange'))
    await vi.advanceTimersByTimeAsync(30_000)
    expect(requests()).toEqual([[undefined, null]])

    const profiles = useTeamProfiles()
    await profiles.refresh()
    await flushPromises()
    expect(shown.text()).toContain('Ops thread')
    await vi.advanceTimersByTimeAsync(15_000)
    const afterJoin = [
      [undefined, null],
      ['ops', null],
      ['ops', '1'],
    ]
    expect(requests()).toEqual(afterJoin)

    await profiles.refresh()
    await flushPromises()
    expect(shown.text()).not.toContain('Ops thread')
    await useConversationsStore().load()
    expect(requests()).toEqual(afterJoin)
  } finally {
    shown.unmount()
    vi.useRealTimers()
  }
})

const opsMember = json({ teams: [{ slug: 'ops', name: 'Ops', mark: 'users', may_edit: false }] })
it.each([
  { membership: 'absent', reply: json({ teams: [] }), denials: 1 },
  { membership: 'unavailable', reply: refused('try_again', 503), denials: 1 },
  { membership: 'inconsistent', reply: opsMember, denials: 2 },
])(
  'retires a revoked list when membership is $membership',
  async ({ membership, reply, denials }) => {
    const visibility = vi.spyOn(document, 'visibilityState', 'get').mockReturnValue('hidden')
    const row = listed('Ops thread', { team: 'ops' })
    const running = listed('Ops running', { team: 'ops', state: 'working' })
    let revoked = false
    const hub = hubStandIn({
      'GET /api/v1/team-profiles': [opsMember, reply, opsMember],
      'GET /api/v1/sessions': [
        () => (revoked ? refused('unknown_team', 404)() : page([row], 'older', [running])()),
      ],
    })
    vi.stubGlobal('fetch', hub.fetch)
    useSessionStore().$patch({
      status: 'in',
      person: { id: membership, name: 'Member' },
      formKey: 'key-1',
    })
    const shown = await mountSuspended(DefaultLayout, { route: '/teams/ops/conversations' })
    const conversations = useConversationsStore()
    const listRequests = () =>
      hub
        .to('GET', '/api/v1/sessions')
        .map(({ query, headers }) => [query.team, headers.get('x-unattended')])
    const profileRequests = () =>
      hub.to('GET', '/api/v1/team-profiles').map(({ headers }) => headers.get('x-unattended'))

    try {
      await flushPromises()
      expect(shown.text()).toContain('Ops thread')
      expect(shown.text()).toContain('Ops running')
      expect(conversations.hasMore).toBe(true)

      vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
      visibility.mockReturnValue('visible')
      document.dispatchEvent(new Event('visibilitychange'))
      await flushPromises()
      const beforeDenial = [
        ['ops', null],
        ['ops', null],
      ]
      expect(listRequests()).toEqual(beforeDenial)
      revoked = true
      await vi.advanceTimersByTimeAsync(45_000)

      expect(shown.text()).not.toContain('Ops thread')
      expect(shown.text()).not.toContain('Ops running')
      expect(conversations.hasMore).toBe(false)
      expect(conversations.team).toBe('ops')
      expect(useTeamProfiles().profiles.value).toEqual([])
      const afterDenial = [...beforeDenial, ...Array.from({ length: denials }, () => ['ops', '1'])]
      expect(listRequests()).toEqual(afterDenial)
      expect(profileRequests()).toEqual([null, '1'])
      document.dispatchEvent(new Event('visibilitychange'))
      await conversations.more()
      await flushPromises()
      expect(listRequests()).toEqual(afterDenial)

      revoked = false
      await useTeamProfiles().refresh()
      await flushPromises()
      expect(shown.text()).toContain('Ops thread')
      expect(shown.text()).toContain('Ops running')
      expect(conversations.hasMore).toBe(true)
      expect(listRequests()).toHaveLength(afterDenial.length + 1)
      expect(listRequests().at(-1)?.[0]).toBe('ops')
    } finally {
      shown.unmount()
      vi.useRealTimers()
    }
  },
)

it('does not poll in a tab that was opened in the background', async () => {
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  vi.spyOn(document, 'visibilityState', 'get').mockReturnValue('hidden')
  const hub = hubStandIn({ 'GET /api/v1/sessions': [page([listed('one')])] })
  vi.stubGlobal('fetch', hub.fetch)
  useSessionStore().$patch({ status: 'in', person: { id: 'ada', name: 'Ada' }, formKey: 'key-1' })
  const shown = await mountSuspended(DefaultLayout)
  await vi.advanceTimersByTimeAsync(60_000)

  expect(hub.to('GET', '/api/v1/sessions')).toHaveLength(1)
  shown.unmount()
  vi.useRealTimers()
})

describe('an open conversation', () => {
  const answer = (text: string) => json(conversation(done(text, { turn_id: text })))

  async function open(routes: Parameters<typeof hubStandIn>[0]) {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
    vi.spyOn(document, 'visibilityState', 'get').mockReturnValue('visible')
    const hub = hubStandIn(routes)
    vi.stubGlobal('fetch', hub.fetch)
    useSessionStore().$patch({ status: 'in', person: { id: 'ada', name: 'Ada' }, formKey: 'key-1' })
    const shown = await mountSuspended(DefaultLayout)
    const chat = useChatStore()
    await chat.open({ team: null, name: 'one' })
    await vi.advanceTimersByTimeAsync(0)
    const reads = () =>
      hub.to('GET', '/api/v1/sessions/one').map(({ headers }) => headers.get('x-unattended'))
    const leave = () => {
      chat.close()
      shown.unmount()
      vi.useRealTimers()
    }
    return { hub, chat, reads, leave }
  }

  it('is read again when the list has news of it, without keeping the session', async () => {
    const { chat, reads, leave } = await open({
      'GET /api/v1/sessions': [
        page([listed('one')]),
        page([listed('one', { unread: true })]),
        page([listed('one')]),
      ],
      'GET /api/v1/sessions/one': [answer('first'), answer('from the phone')],
    })
    expect(reads()).toEqual([null])
    await vi.advanceTimersByTimeAsync(15_000)
    expect(reads()).toEqual([null, '1'])
    expect(chat.conversation?.messages[0]?.turn?.turn_id).toBe('from the phone')
    // No news, no reading.
    await vi.advanceTimersByTimeAsync(60_000)
    expect(reads()).toHaveLength(2)
    leave()
  })

  it('follows a turn that began elsewhere, and nobody counts as present', async () => {
    const stream = openStream()
    const running = json(conversation(turn()))
    const { hub, chat, reads, leave } = await open({
      'GET /api/v1/sessions': [page([listed('one')]), page([listed('one', { state: 'working' })])],
      'GET /api/v1/sessions/one': [answer('first'), running, running, answer('last')],
      'GET /api/v1/turns/t1/events': [stream.answer, ended],
    })
    await vi.advanceTimersByTimeAsync(15_000)
    expect(chat.liveTurn?.turn_id).toBe('t1')
    stream.send(event(1))
    await vi.advanceTimersByTimeAsync(0)
    expect(reads()).toEqual([null, '1', '1'])
    // The events tell the rest: the list asks for no reading of its own.
    await vi.advanceTimersByTimeAsync(9000)
    expect(reads()).toHaveLength(3)
    const [first] = hub.to('GET', '/api/v1/turns/t1/events')
    expect(first?.headers.get('x-unattended')).toBe('1')
    // The person acts here: from then on they are present.
    await chat.refresh()
    expect(reads().at(-1)).toBeNull()
    leave()
  })

  it('is read again when the tab is shown again', async () => {
    const { chat, reads, leave } = await open({
      'GET /api/v1/sessions': [page([listed('one')])],
      'GET /api/v1/sessions/one': [answer('first'), answer('read on the phone')],
    })
    document.dispatchEvent(new Event('visibilitychange'))
    await vi.advanceTimersByTimeAsync(0)
    expect(reads()).toEqual([null, null])
    expect(chat.conversation?.messages[0]?.turn?.turn_id).toBe('read on the phone')
    leave()
  })
})
