import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { followTurn } from '../../app/utils/followTurn'
import { ended, event, hubStandIn, noAnswer, openStream, refused, streamOf } from '../hubStandIn'

const path = '/api/v1/turns/t1/events'
let stop = () => {}

function follow(answers: Parameters<typeof hubStandIn>[0][string]) {
  const hub = hubStandIn({ [`GET ${path}`]: answers })
  vi.stubGlobal('fetch', hub.fetch)
  const seen: number[] = []
  const said: string[] = []
  stop = followTurn('t1', {
    event: ({ sequence }) => seen.push(sequence),
    connected: (is) => said.push(is ? 'connected' : 'broken'),
    ended: () => said.push('ended'),
    signedOut: () => said.push('signed out'),
    unattended: () => false,
  })
  const positions = () => hub.asked.map(({ headers }) => headers.get('last-event-id'))
  return { seen, said, positions, hub }
}

describe('followTurn', () => {
  beforeEach(() => void vi.useFakeTimers())
  afterEach(() => {
    stop()
    vi.useRealTimers()
    vi.unstubAllGlobals()
  })

  it('goes on behind the last event after the stream has ended', async () => {
    const { seen, said, positions } = follow([
      streamOf(event(1), event(2)),
      streamOf(event(3)),
      ended,
    ])
    await vi.advanceTimersByTimeAsync(10_000)

    expect(seen).toEqual([1, 2, 3])
    expect(positions()).toEqual([null, '2', '3'])
    // The hub ends a stream on purpose, so nothing was broken.
    expect(said).toEqual(['connected', 'connected', 'ended'])
  })

  it('takes an event once, also when the hub sends it again', async () => {
    const { seen } = follow([
      streamOf(event(1), event(2), event(2)),
      streamOf(event(1), event(2), event(3)),
      ended,
    ])
    await vi.advanceTimersByTimeAsync(10_000)

    expect(seen).toEqual([1, 2, 3])
  })

  it('reads an event that comes in pieces', async () => {
    const stream = openStream()
    const { seen } = follow([stream.answer])
    await vi.advanceTimersByTimeAsync(0)
    const text = `id: 7\ndata: ${JSON.stringify(event(7, 'reply.text', { text: 'Да' }))}\n\n`
    stream.write(text.slice(0, 30))
    await vi.advanceTimersByTimeAsync(0)
    expect(seen).toEqual([])
    stream.write(text.slice(30))
    await vi.advanceTimersByTimeAsync(0)

    expect(seen).toEqual([7])
  })

  it('comes back after a lost connection, slower each time', async () => {
    const { said, hub } = follow([noAnswer, noAnswer, refused('try_again', 503), ended])
    await vi.advanceTimersByTimeAsync(999)
    expect(hub.asked).toHaveLength(1)
    await vi.advanceTimersByTimeAsync(1)
    expect(hub.asked).toHaveLength(2)
    await vi.advanceTimersByTimeAsync(1999)
    expect(hub.asked).toHaveLength(2)
    await vi.advanceTimersByTimeAsync(10_000)

    expect(said).toEqual(['broken', 'broken', 'broken', 'ended'])
  })

  it('goes on behind the last event when a stream breaks', async () => {
    const stream = openStream()
    const { seen, said, positions } = follow([stream.answer, streamOf(event(5)), ended])
    await vi.advanceTimersByTimeAsync(0)
    stream.send(event(4))
    await vi.advanceTimersByTimeAsync(0)
    stream.fail()
    await vi.advanceTimersByTimeAsync(10_000)

    expect(seen).toEqual([4, 5])
    expect(positions()).toEqual([null, '4', '5'])
    expect(said).toEqual(['connected', 'broken', 'connected', 'ended'])
  })

  it('stops when the session is over', async () => {
    const { said, hub } = follow([refused('unauthorized', 401)])
    await vi.advanceTimersByTimeAsync(60_000)

    expect(said).toEqual(['signed out'])
    expect(hub.asked).toHaveLength(1)
  })

  it('does not ask again for a turn that the hub does not give', async () => {
    const { said, hub } = follow([refused('unknown_turn', 404)])
    await vi.advanceTimersByTimeAsync(60_000)

    expect(said).toEqual(['ended'])
    expect(hub.asked).toHaveLength(1)
  })

  it('is silent after it was stopped', async () => {
    const stream = openStream()
    const { seen, said, hub } = follow([stream.answer])
    await vi.advanceTimersByTimeAsync(0)
    stop()
    stream.send(event(1))
    await vi.advanceTimersByTimeAsync(60_000)

    expect(seen).toEqual([])
    expect(said).toEqual(['connected'])
    expect(hub.asked).toHaveLength(1)
  })
})
