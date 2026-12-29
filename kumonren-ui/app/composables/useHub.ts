import { useSessionStore } from '~/stores/session'

/**
 * The client of a signed-in person. It sends the form key with every change, and
 * a 401 from any route leads back to the sign-in.
 */
export function useHub() {
  const session = useSessionStore()
  const api = useApiClient({
    baseUrl: window.location.origin,
    fetch: (request) => {
      request.signal.throwIfAborted()
      return globalThis.fetch(request)
    },
  })
  api.use({
    onRequest({ request }) {
      const reads = request.method === 'GET' || request.method === 'HEAD'
      if (!reads && session.formKey) request.headers.set('x-form-key', session.formKey)
      return request
    },
    async onResponse({ request, response }) {
      if (request.signal.aborted) return
      if (response.status === 401) await session.expired()
      if (response.status === 403) {
        const { error } = (await response.clone().json()) as { error?: string }
        // Another tab has signed in again: its session has another key.
        if (!request.signal.aborted && error === 'invalid_form_key') await session.load()
      }
    },
  })
  return api
}
