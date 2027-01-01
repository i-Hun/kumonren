import type { InjectionKey } from 'vue'
import { byItself } from '~/utils/conversationReads'

const key: InjectionKey<() => boolean> = Symbol('unattended')

/** A page that reads again by itself says so to everything that stands on it. */
export function provideUnattended(lastReading: () => boolean) {
  provide(key, lastReading)
}

/**
 * The headers of a reading that follows from what the page shows. A reading that
 * the person asks for by a press goes without them.
 */
export function useUnattended() {
  const lastReading = inject(key, () => false)
  return () => byItself(lastReading())
}
