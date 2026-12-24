import { randomId } from './randomId'

/**
 * The idempotency key of the message that is on its way. The same text to the
 * same conversation keeps its key until the hub confirms it, so a repeat after a
 * lost answer is not stored twice.
 */
export function createOutbox() {
  let waiting: { to: string; text: string; key: string } | null = null

  return {
    keyFor(to: string, text: string): string {
      if (waiting?.to !== to || waiting.text !== text) waiting = { to, text, key: randomId() }
      return waiting.key
    },
    /** Confirmed, or the key can no longer be used. */
    clear() {
      waiting = null
    },
  }
}
