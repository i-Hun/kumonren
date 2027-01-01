import { createParser } from 'eventsource-parser'
import type { TurnEvent } from '~/types/chat'

export interface Listener {
  /** Each event of the turn once, in order. */
  event: (event: TurnEvent) => void
  /** Whether events arrive at the moment. */
  connected: (now: boolean) => void
  /** The turn has no more events, or the hub does not give them. */
  ended: () => void
  signedOut: () => void
  /** Whether the reading may not keep the session: the person did not ask for it. */
  unattended: () => boolean
}

const firstPauseMs = 1000
const longestPauseMs = 15_000

/**
 * Reads the events of a turn until it ends. After a break it goes on behind the
 * last event it got. The `EventSource` of the browser hides the status of an
 * answer, so it could not tell an ended session from a lost connection.
 *
 * Returns what stops the reading.
 */
export function followTurn(turnId: string, listener: Listener): () => void {
  const stopper = new AbortController()
  void read(turnId, listener, stopper.signal)
  return () => stopper.abort()
}

async function read(turnId: string, listener: Listener, signal: AbortSignal) {
  let last = 0
  let pause = firstPauseMs
  const take = (event: TurnEvent) => {
    if (signal.aborted || event.sequence <= last) return
    last = event.sequence
    pause = firstPauseMs
    listener.event(event)
  }
  while (!signal.aborted) {
    const status = await connect(turnId, last, take, listener, signal)
    if (signal.aborted) return
    if (status === 401) return listener.signedOut()
    // 204: the turn ended and nothing is left. Another refusal will not change.
    if (status === 204 || (status >= 400 && status < 500)) return listener.ended()
    // The hub also ends a stream to check the session again: that is no break.
    if (status !== 200) listener.connected(false)
    await sleep(pause, signal)
    pause = Math.min(pause * 2, longestPauseMs)
  }
}

/** One connection to its end. 0: it broke, or there was none. */
async function connect(
  turnId: string,
  last: number,
  take: (event: TurnEvent) => void,
  listener: Listener,
  signal: AbortSignal,
): Promise<number> {
  try {
    const headers: Record<string, string> = { accept: 'text/event-stream' }
    if (last > 0) headers['last-event-id'] = String(last)
    if (listener.unattended()) headers['x-unattended'] = '1'
    const url = `/api/v1/turns/${encodeURIComponent(turnId)}/events`
    const response = await fetch(url, { headers, signal, cache: 'no-store' })
    if (response.status !== 200 || !response.body) return response.status
    listener.connected(true)
    const parser = createParser({
      onEvent: ({ data }) => take(JSON.parse(data) as TurnEvent),
    })
    const text = new TextDecoder()
    const reader = response.body.getReader()
    for (;;) {
      const { done, value } = await reader.read()
      if (done) return 200
      parser.feed(text.decode(value, { stream: true }))
    }
  } catch {
    return 0
  }
}

function sleep(ms: number, signal: AbortSignal): Promise<void> {
  return new Promise((resolve) => {
    const timer = setTimeout(resolve, ms)
    signal.addEventListener('abort', () => {
      clearTimeout(timer)
      resolve()
    })
  })
}
