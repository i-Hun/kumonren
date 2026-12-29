import { createPinia, setActivePinia } from 'pinia'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { useChatStore } from '~/stores/chat'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, noAnswer, refused } from '../hubStandIn'

const me = (id: string, key: string, administrator = false) =>
  json({ person: { id, name: id }, form_key: key, administrator })
const ways = { 'GET /api/v1/sign-in': [json({ kind: 'token' })] }

function start(routes: Parameters<typeof hubStandIn>[0]) {
  const hub = hubStandIn(routes)
  vi.stubGlobal('fetch', hub.fetch)
  return { hub, session: useSessionStore(), chat: useChatStore() }
}

describe('the session', () => {
  beforeEach(() => setActivePinia(createPinia()))
  afterEach(() => vi.unstubAllGlobals())

  it('starts with the sign-in for nobody', async () => {
    const { session } = start({ ...ways, 'GET /api/v1/me': [refused('unauthorized', 401)] })
    await session.load()

    expect(session.status).toBe('out')
    expect(session.way).toEqual({ kind: 'token' })
    expect(session.problem).toBeNull()
  })

  it('tells a hub that does not answer from a person who is not signed in', async () => {
    const { session } = start({ 'GET /api/v1/me': [noAnswer, me('ada', 'k')] })
    await session.load()
    expect(session.status).toBe('unreachable')
    await session.load()
    expect(session.status).toBe('in')
  })

  it('signs in with the token and out with the form key', async () => {
    const { session, hub } = start({
      ...ways,
      'POST /api/v1/browser-session': [
        refused('unauthorized', 401),
        json({ person: { id: 'local', name: 'local' }, form_key: 'k-1' }),
      ],
      'GET /api/v1/me': [me('local', 'k-1', true)],
      'DELETE /api/v1/browser-session': [noAnswer, () => new Response(null, { status: 204 })],
    })
    await session.signIn('wrong')
    expect(session.status).not.toBe('in')
    expect(session.problem).toBe('This is not the token of this hub.')
    await session.signIn('right')
    expect(session.status).toBe('in')
    expect(session.problem).toBeNull()
    // The answer to the token does not tell it: the store has asked.
    expect(session.administrator).toBe(true)

    await session.signOut()
    // No answer: the session may still live, so nobody is told that it is over.
    expect(session.status).toBe('in')
    await session.signOut()
    expect(session.status).toBe('out')
    expect(session.administrator).toBe(false)
    const out = hub.to('DELETE', '/api/v1/browser-session')
    expect(out.map(({ headers }) => headers.get('x-form-key'))).toEqual(['k-1', 'k-1'])
  })

  it('keeps unsent words for the same person and hides them from another', async () => {
    const { session, chat } = start({
      ...ways,
      'GET /api/v1/me': [me('ada', 'k-1'), me('ada', 'k-2'), me('bob', 'k-3')],
    })
    await session.load()
    chat.drafts['/c/one'] = 'secret'
    await session.expired()
    await session.load()
    expect(chat.drafts['/c/one']).toBe('secret')
    await session.expired()
    await session.load()
    expect(chat.drafts).toEqual({})
  })

  it('does not keep administrator access or capabilities after expiry or a new session', async () => {
    const withCapabilities = json({
      person: { id: 'ada', name: 'Ada' },
      form_key: 'k-1',
      administrator: true,
      setup_available: true,
      version_available: true,
    })
    const { session } = start({
      ...ways,
      'GET /api/v1/me': [withCapabilities, me('bob', 'k-2'), withCapabilities],
    })
    await session.load()
    expect(session).toMatchObject({
      administrator: true,
      setupAvailable: true,
      versionAvailable: true,
    })
    await session.load()
    expect(session).toMatchObject({
      administrator: false,
      setupAvailable: false,
      versionAvailable: false,
    })
    await session.load()
    await session.expired()
    expect(session).toMatchObject({
      administrator: false,
      setupAvailable: false,
      versionAvailable: false,
    })
  })
})
