import { createPinia, setActivePinia } from 'pinia'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { useConversationsStore } from '~/stores/conversations'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, listed, page, refused } from '../hubStandIn'

const path = '/api/v1/sessions'
const list = `GET ${path}`

function start(routes: Parameters<typeof hubStandIn>[0]) {
  const hub = hubStandIn(routes)
  vi.stubGlobal('fetch', hub.fetch)
  useSessionStore().$patch({ status: 'in', person: { id: 'ada', name: 'Ada' }, formKey: 'key-1' })
  const conversations = useConversationsStore()
  const names = () => conversations.entries?.map(({ name }) => name)
  return { hub, conversations, names }
}

/** An answer that the test gives later. */
function later() {
  let give = (_: Response) => {}
  const answered = new Promise<Response>((resolve) => (give = resolve))
  return { answer: () => answered, give: (response: () => Response) => give(response()) }
}

describe('the conversations that are refreshed by a timer', () => {
  beforeEach(() => setActivePinia(createPinia()))
  afterEach(() => vi.unstubAllGlobals())

  const at = (name: string, hour: number, fields = {}) =>
    listed(name, { last_message_at: `2026-12-24T0${hour}:00:00Z`, ...fields })

  const unattended = (hub: ReturnType<typeof start>['hub']) =>
    hub.to('GET', path).map(({ headers }) => headers.get('x-unattended'))

  it('says that nobody attends a refresh and the readings that it causes', async () => {
    const { hub, conversations } = start({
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
    await conversations.load()

    expect(unattended(hub)).toEqual([null, null, '1', '1', '1', null])
  })

  it('stays unattended while the first reading keeps failing', async () => {
    const { hub, conversations } = start({ [list]: [refused('try_again', 503), page([])] })
    await conversations.load()
    await conversations.refresh()

    expect(unattended(hub)).toEqual([null, '1'])
  })

  it('shows older ones that were asked for during a refresh', async () => {
    const first = later()
    const { hub, conversations, names } = start({
      [list]: [
        page([at('c', 7)], 'after-c'),
        first.answer,
        page([at('c', 7)], 'after-c'),
        page([at('b', 6)]),
      ],
    })
    await conversations.load()
    const refreshing = conversations.refresh()
    const older = conversations.more()
    first.give(page([at('c', 7)], 'after-c'))
    await Promise.all([refreshing, older])

    expect(names()).toEqual(['c', 'b'])
    expect(unattended(hub)).toEqual([null, '1', null, null])
  })

  it('shows older ones asked for during a refresh after a failure to show them', async () => {
    const first = later()
    const { conversations, names } = start({
      [list]: [
        page([at('c', 7)], 'after-c'),
        refused('try_again', 503),
        first.answer,
        page([at('c', 7)], 'after-c'),
        page([at('b', 6)]),
      ],
    })
    await conversations.load()
    await conversations.more()
    const refreshing = conversations.refresh()
    const older = conversations.more()
    first.give(page([at('c', 7)], 'after-c'))
    await Promise.all([refreshing, older])

    expect(names()).toEqual(['c', 'b'])
  })

  it('reads again when a row is read while a reading is under way', async () => {
    const first = later()
    const unread = () => page([listed('a', { unread: true })])
    const { conversations } = start({ [list]: [unread(), first.answer, page([listed('a')])] })
    await conversations.load()
    const loading = conversations.load()
    conversations.seen({ team: null, name: 'a' })
    first.give(unread())
    await loading

    expect(conversations.entries?.[0]?.unread).toBe(false)
  })
})
