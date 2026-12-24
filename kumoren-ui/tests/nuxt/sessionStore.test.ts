import { createPinia, setActivePinia } from 'pinia'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { useChatStore } from '~/stores/chat'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, noAnswer, refused } from '../hubStandIn'

const me = (id: string, key: string) => json({ person: { id, name: id }, form_key: key })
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
      'POST /api/v1/browser-session': [refused('unauthorized', 401), me('local', 'k-1')],
      'DELETE /api/v1/browser-session': [noAnswer, () => new Response(null, { status: 204 })],
    })
    await session.signIn('wrong')
    expect(session.status).not.toBe('in')
    expect(session.problem).toBe('This is not the token of this hub.')
    await session.signIn('right')
    expect(session.status).toBe('in')
    expect(session.problem).toBeNull()

    await session.signOut()
    // No answer: the session may still live, so nobody is told that it is over.
    expect(session.status).toBe('in')
    await session.signOut()
    expect(session.status).toBe('out')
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
})
