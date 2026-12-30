import { createPinia, setActivePinia } from 'pinia'
import { afterEach, expect, it, vi } from 'vitest'
import { useConversationsStore } from '~/stores/conversations'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, page, refused } from '../hubStandIn'

afterEach(() => vi.unstubAllGlobals())

it('keeps the newer branch retry key when the original branch answers after a team switch', async () => {
  setActivePinia(createPinia())
  useSessionStore().$patch({ status: 'in', person: { id: 'ada', name: 'Ada' }, formKey: 'key-1' })
  const conversations = useConversationsStore()
  const address = { team: 'ops', name: 'one' }
  const point = { from: 'assistant', sequence: 1 } as const
  const endpoint = '/api/v1/teams/ops/sessions/one/branch'
  const received = Promise.withResolvers<undefined>()
  const late = Promise.withResolvers<Response>()
  const stored = json({ name: 'first-branch' }, 201)
  const hub = hubStandIn({
    'GET /api/v1/sessions': [page([])],
    [`POST ${endpoint}`]: [
      () => {
        received.resolve(undefined)
        return late.promise
      },
      stored,
      refused('try_again', 503),
    ],
  })
  vi.stubGlobal('fetch', hub.fetch)

  await conversations.load('ops')
  const original = conversations.branch(address, point)
  await received.promise
  await conversations.load('qa')
  await conversations.load('ops')
  expect((await conversations.branch(address, point)).ok).toBe(true)
  expect(await conversations.branch(address, point)).toMatchObject({ status: 503 })
  late.resolve(stored())
  expect((await original).ok).toBe(true)
  expect(await conversations.branch(address, point)).toMatchObject({ status: 503 })

  const keys = hub.to('POST', endpoint).map(({ headers }) => headers.get('idempotency-key'))
  expect(keys).toEqual(Array.from({ length: 4 }, () => expect.any(String)))
  const [first, replay, newer, retry] = keys
  expect(replay).toBe(first)
  expect(newer).not.toBe(first)
  expect(retry).toBe(newer)
})
