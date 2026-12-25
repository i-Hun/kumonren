import { useSessionStore } from '~/stores/session'

/**
 * Reads the data of a page when it opens, and again when the person is back
 * after the session has ended: the page stays, with what was typed on it.
 */
export function useWhenSignedIn(read: () => unknown) {
  const session = useSessionStore()
  onMounted(read)
  watch(
    () => session.person?.id,
    (id) => {
      if (id !== undefined) void read()
    },
  )
}
