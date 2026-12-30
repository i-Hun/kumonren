import { createPinia, setActivePinia } from 'pinia'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { useChatStore } from '~/stores/chat'
import { useConversationsStore } from '~/stores/conversations'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, listed, noAnswer, page, refused } from '../hubStandIn'

const path = '/api/v1/sessions'
const list = `GET ${path}`
const gone = () => new Response(null, { status: 204 })
const signedIn = { status: 'in', person: { id: 'ada', name: 'Ada' }, formKey: 'key-1' } as const

function start(routes: Parameters<typeof hubStandIn>[0]) {
  const hub = hubStandIn(routes)
  vi.stubGlobal('fetch', hub.fetch)
  const session = useSessionStore()
  session.$patch(signedIn)
  const conversations = useConversationsStore()
  const names = () => conversations.entries?.map(({ name }) => name)
  const cursors = () => hub.to('GET', path).map(({ query }) => query.cursor)
  return { hub, session, conversations, names, cursors }
}

/** An answer that the test gives later. */
function later() {
  let give = (_: Response) => {}
  const answered = new Promise<Response>((resolve) => (give = resolve))
  return { answer: () => answered, give: (response: () => Response) => give(response()) }
}

describe('the conversations', () => {
  beforeEach(() => setActivePinia(createPinia()))
  afterEach(() => vi.unstubAllGlobals())

  it('are unknown until the hub has answered', async () => {
    const { conversations, names } = start({ [list]: [page([listed('two'), listed('one')])] })
    expect(conversations.entries).toBeNull()
    const loading = conversations.load()
    expect(conversations.loading).toBe(true)
    await loading

    expect(names()).toEqual(['two', 'one'])
    expect(conversations.loading).toBe(false)
    expect(conversations.hasMore).toBe(false)
  })

  it('are read once more for many calls at once', async () => {
    const first = later()
    const { conversations, names, cursors } = start({
      [list]: [first.answer, page([listed('new')])],
    })
    const all = [conversations.load(), conversations.load(), conversations.load()]
    first.give(page([listed('old')]))
    await Promise.all(all)

    expect(cursors()).toHaveLength(2)
    expect(names()).toEqual(['new'])
  })

  it('go on with older ones, and a refresh keeps the pages that were opened', async () => {
    const { conversations, names, cursors } = start({
      [list]: [
        page([listed('d'), listed('c')], 'after-c'),
        page([listed('b'), listed('a')], 'after-a'),
        // Meanwhile `a` got a message and moved to the top; `c` was removed elsewhere.
        page([listed('a'), listed('d')], 'after-d'),
        page([listed('b')]),
      ],
    })
    await conversations.load()
    expect(conversations.hasMore).toBe(true)
    await conversations.more()
    expect(names()).toEqual(['d', 'c', 'b', 'a'])

    await conversations.load()
    expect(names()).toEqual(['a', 'd', 'b'])
    expect(cursors()).toEqual([undefined, 'after-c', undefined, 'after-d'])
    expect(conversations.hasMore).toBe(false)
    await conversations.more()
    expect(cursors()).toHaveLength(4)
  })

  it('ask for the older ones once when the button is pressed twice', async () => {
    const { conversations, cursors } = start({
      [list]: [page([listed('b')], 'after-b'), page([listed('a')])],
    })
    await conversations.load()
    await Promise.all([conversations.more(), conversations.more()])

    expect(cursors()).toEqual([undefined, 'after-b'])
  })

  it('that were known stay when the hub does not answer', async () => {
    const { conversations, names } = start({
      [list]: [
        page([listed('b')], 'after-b'),
        noAnswer,
        page([listed('b')], 'after-b'),
        page([listed('a')]),
      ],
    })
    await conversations.load()
    await conversations.more()
    expect(conversations.problem).toContain('No answer from the hub')
    expect(names()).toEqual(['b'])
    expect(conversations.loading).toBe(false)
    // The next reading also brings what was asked for.
    await conversations.load()
    expect(conversations.problem).toBeNull()
    expect(names()).toEqual(['b', 'a'])
  })

  it('have a new one at the top as soon as its message is stored', async () => {
    const chat = useChatStore()
    chat.agents = {
      model: 'm-1',
      models: ['m-1'],
      teams: [],
      profile: 'guided',
      mattermost: false,
      company_sign_in: false,
      autonomy: 'full' as const,
    }
    const to = { team: null, name: chat.nextName }
    const { conversations, names } = start({
      [list]: [page([listed('one')]), page([listed(to.name), listed('one')])],
      [`POST ${path}/${to.name}/messages`]: [
        refused('try_again', 503),
        json({ sequence: 1, replayed: false }, 202),
      ],
    })
    await conversations.load()
    await chat.send(to, 'Hello')
    expect(names()).toEqual(['one'])
    await chat.send(to, 'Hello')
    await vi.waitFor(() => expect(names()).toEqual([to.name, 'one']))
  })

  it.each([
    { status: 'unknown', response: refused('try_again', 503), reuse: true },
    { status: 'confirmed', response: json({ name: 'branch' }, 201), reuse: false },
    { status: 'refused', response: refused('branch_unavailable', 409), reuse: false },
  ])('handles a $status branch on a team switch', async ({ response, reuse }) => {
    const first = later()
    const branch = '/api/v1/teams/ops/sessions/one/branch'
    const { conversations, hub, names } = start({
      [list]: [page([listed('one', { team: 'ops' })]), page([listed('two', { team: 'qa' })])],
      [`POST ${branch}`]: [first.answer, refused('try_again', 503)],
    })
    const address = { team: 'ops', name: 'one' }
    const point = { from: 'assistant', sequence: 1 } as const
    await conversations.load('ops')
    const pending = conversations.branch(address, point)
    await conversations.load('qa')
    first.give(response)
    await pending

    expect(names()).toEqual(['two'])
    await conversations.branch(address, point)

    const keys = hub.to('POST', branch).map(({ headers }) => headers.get('idempotency-key'))
    expect(keys).toEqual([expect.any(String), expect.any(String)])
    expect(keys[0] === keys[1]).toBe(reuse)
    expect(hub.to('GET', path).map(({ query }) => query.team)).toEqual(['ops', 'qa'])
  })

  it('does not share branch keys with another person or clear their retry on a late answer', async () => {
    const first = later()
    const branch = `${path}/one/branch`
    const { conversations, hub, session } = start({
      'GET /api/v1/me': [
        json({ person: signedIn.person, form_key: signedIn.formKey }),
        json({ person: { id: 'bob', name: 'Bob' }, form_key: 'key-2' }),
      ],
      [`POST ${branch}`]: [first.answer, refused('try_again', 503), refused('try_again', 503)],
    })
    const address = { team: null, name: 'one' }
    const point = { from: 'user', sequence: 1 } as const
    await session.load()
    const pending = conversations.branch(address, point)
    await session.load()
    await conversations.branch(address, point)
    first.give(json({ name: 'branch' }, 201))
    await pending
    await conversations.branch(address, point)

    const keys = hub.to('POST', branch).map(({ headers }) => headers.get('idempotency-key'))
    expect(keys).toEqual([expect.any(String), expect.any(String), expect.any(String)])
    expect(keys[0]).not.toBe(keys[1])
    expect(keys[2]).toBe(keys[1])
    expect(hub.to('GET', path)).toHaveLength(0)
  })

  it('take a new title as the hub stored it, with the form key', async () => {
    const team = listed('one', { team: 'ops' })
    const { conversations, hub } = start({
      [list]: [page([team, listed('one')])],
      'PUT /api/v1/teams/ops/sessions/one/title': [json({ title: 'Weeks' })],
    })
    await conversations.load()
    const renaming = conversations.rename(team, ' Weeks ')
    expect(conversations.entries?.[0]?.title).toBe('one')
    expect((await renaming).ok).toBe(true)

    // The names of two agents may be equal: only one of them has changed.
    expect(conversations.entries?.map(({ title }) => title)).toEqual(['Weeks', 'one'])
    expect(conversations.titleOf({ team: 'ops', name: 'one' })).toBe('Weeks')
    expect(conversations.titleOf({ team: null, name: 'other' })).toBeNull()
    const [asked] = hub.to('PUT', '/api/v1/teams/ops/sessions/one/title')
    expect(asked?.body).toEqual({ title: ' Weeks ' })
    expect(asked?.headers.get('x-form-key')).toBe('key-1')
  })

  it('keep the title that the hub refused to change', async () => {
    const { conversations } = start({
      [list]: [page([listed('one')])],
      [`PUT ${path}/one/title`]: [refused('invalid_title', 422), noAnswer],
    })
    await conversations.load()
    const entry = conversations.entries![0]!
    expect(await conversations.rename(entry, '')).toMatchObject({ code: 'invalid_title' })
    expect(await conversations.rename(entry, 'x')).toMatchObject({ status: 0 })
    expect(conversations.titleOf(entry)).toBe('one')
  })

  it('lose a removed one only when the hub says so', async () => {
    const { conversations, names, hub } = start({
      [list]: [page([listed('b'), listed('a')]), page([listed('b'), listed('a')]), page([])],
      [`DELETE ${path}/b`]: [refused('try_again', 503), gone],
    })
    await conversations.load()
    const entry = conversations.entries![0]!
    expect((await conversations.remove(entry)).ok).toBe(false)
    expect(names()).toEqual(['b', 'a'])
    expect((await conversations.remove(entry)).ok).toBe(true)
    expect(names()).toEqual(['a'])
    expect(hub.to('DELETE', `${path}/b`)[1]?.headers.get('x-form-key')).toBe('key-1')
  })

  it('are read again after a refused change, as something was not as it looked', async () => {
    const { conversations, names } = start({
      [list]: [page([listed('b'), listed('a')]), page([listed('a')]), page([])],
      [`PUT ${path}/b/title`]: [refused('unknown_session', 404)],
      [`DELETE ${path}/a`]: [refused('unknown_session', 404)],
    })
    await conversations.load()
    await conversations.rename(listed('b'), 'x')
    await vi.waitFor(() => expect(names()).toEqual(['a']))
    await conversations.remove(listed('a'))
    await vi.waitFor(() => expect(names()).toEqual([]))
  })

  it('leave the end of the session to the sign-in', async () => {
    const { conversations, session, names, cursors } = start({
      [list]: [page([listed('a')]), refused('unauthorized', 401)],
      [`PUT ${path}/a/title`]: [refused('unauthorized', 401)],
      'GET /api/v1/sign-in': [json({ kind: 'token' })],
    })
    await conversations.load()
    await conversations.rename(listed('a'), 'x')
    expect(session.status).toBe('out')
    expect(conversations.loading).toBe(false)
    expect(cursors()).toHaveLength(1)

    await conversations.load()
    expect(conversations.problem).toBeNull()
    expect(names()).toEqual(['a'])
  })

  it('do not get a removed one back from a reading that began before', async () => {
    const old = later()
    const { conversations, names } = start({
      [list]: [page([listed('b'), listed('a')]), old.answer, page([listed('a')])],
      [`DELETE ${path}/b`]: [gone],
    })
    await conversations.load()
    const reading = conversations.load()
    await conversations.remove(conversations.entries![0]!)
    const seen: unknown[] = []
    conversations.$subscribe(() => seen.push(names()), { flush: 'sync' })
    old.give(page([listed('b'), listed('a')]))
    await reading

    expect(names()).toEqual(['a'])
    expect(seen).not.toContainEqual(['b', 'a'])
  })

  it('are forgotten at the sign-out, also by a late answer', async () => {
    const [reading, renaming] = [later(), later()]
    const { conversations, session } = start({
      [list]: [page([listed('secret')], 'next'), reading.answer],
      [`PUT ${path}/secret/title`]: [renaming.answer],
      'DELETE /api/v1/browser-session': [gone],
      'GET /api/v1/sign-in': [json({ kind: 'token' })],
    })
    await conversations.load()
    const waiting = [
      conversations.load(),
      conversations.rename(conversations.entries![0]!, 'More secret'),
    ]
    await session.signOut()
    expect(conversations.entries).toBeNull()
    reading.give(page([listed('secret')]))
    renaming.give(json({ title: 'More secret' }))
    await Promise.all(waiting)

    expect(conversations.entries).toBeNull()
    expect(conversations.hasMore).toBe(false)
    expect(conversations.loading).toBe(false)
  })

  it('are not shown to another person', async () => {
    const ada = later()
    const me = (id: string) => json({ person: { id, name: id }, form_key: id })
    const { conversations, session, names } = start({
      'GET /api/v1/me': [me('ada'), me('bob')],
      [list]: [page([listed('of ada')]), ada.answer, page([listed('of bob')])],
    })
    await session.load()
    await conversations.load()
    const late = conversations.load()
    await session.load()
    expect(conversations.entries).toBeNull()
    await conversations.load()
    ada.give(page([listed('of ada')]))
    await late

    expect(names()).toEqual(['of bob'])
  })

  const names2 = (found: { name: string }[] | null) => found?.map(({ name }) => name)
  const at = (name: string, hour: number, fields = {}) =>
    listed(name, { last_message_at: `2026-12-24T0${hour}:00:00Z`, ...fields })

  it('refreshes the first page and keeps the later ones', async () => {
    const running = at('z', 1, { state: 'working' })
    const { conversations, names, cursors } = start({
      [list]: [
        page([at('d', 8), at('c', 7)], 'after-c'),
        page([at('b', 6), at('a', 5)], 'after-a'),
        // `a` got a message, `d` was removed elsewhere.
        page([at('a', 9), at('c', 7)], 'after-c2', [running]),
      ],
    })
    await conversations.load()
    await conversations.more()
    await conversations.refresh()

    expect(names()).toEqual(['a', 'c', 'b'])
    expect(names2(conversations.active)).toEqual(['z'])
    expect(cursors()).toEqual([undefined, 'after-c', undefined])
    expect(conversations.hasMore).toBe(true)
  })

  it('reads all again when an older row that ran is not running any more', async () => {
    const { conversations, cursors } = start({
      [list]: [
        page([at('c', 7)], 'after-c'),
        page([at('b', 6, { state: 'working' })]),
        page([at('c', 7)], 'after-c'),
        page([at('c', 7)], 'after-c'),
        page([at('b', 6)]),
      ],
    })
    await conversations.load()
    await conversations.more()
    await conversations.refresh()

    expect(cursors()).toHaveLength(5)
    expect(conversations.entries?.map(({ state }) => state)).toEqual(['idle', 'idle'])
  })

  it('drops the answer of a refresh that a rename overtook', async () => {
    const first = later()
    const { conversations, names } = start({
      [list]: [page([listed('a')]), first.answer, page([listed('a', { title: 'New' })])],
      'PUT /api/v1/sessions/a/title': [json({ title: 'New' })],
    })
    await conversations.load()
    const refreshing = conversations.refresh()
    await conversations.rename({ team: null, name: 'a' }, 'New')
    first.give(page([listed('stale')]))
    await refreshing

    await vi.waitFor(() => expect(conversations.entries?.[0]?.title).toBe('New'))
    expect(names()).toEqual(['a'])
  })

  it('takes the news from a row that was read', async () => {
    const { conversations } = start({
      [list]: [page([listed('a', { unread: true })], null, [listed('a', { unread: true })])],
    })
    await conversations.load()
    conversations.seen({ team: null, name: 'a' })

    expect(conversations.entries?.[0]?.unread).toBe(false)
    expect(conversations.active[0]?.unread).toBe(false)
  })
})
