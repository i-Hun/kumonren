import { randomId } from './randomId'

/**
 * The idempotency keys of the messages that are on their way, one for each
 * conversation. The same text to the same conversation keeps its key until the
 * hub confirms it, so a repeat after a lost answer is not stored twice.
 */
export function createOutbox() {
  const waiting = new Map<string, { text: string; key: string }>()

  return {
    keyFor(to: string, text: string): string {
      const known = waiting.get(to)
      if (known?.text === text) return known.key
      const key = randomId()
      waiting.set(to, { text, key })
      return key
    },
    /** Drop a settled key, or forget the slot when no key is given. */
    drop(to: string, key?: string) {
      if (key === undefined || waiting.get(to)?.key === key) waiting.delete(to)
    },
    clear() {
      waiting.clear()
    },
  }
}
