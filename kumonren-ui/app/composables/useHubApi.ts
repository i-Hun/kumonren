/** The client of the hub for the signed-in browser. A change carries the form
 * key that the session has at that moment: the person may have signed in again
 * in another tab. */
export function useHubApi() {
  const { formKey, refresh } = useSession()
  const api = useApiClient({ baseUrl: window.location.origin })
  api.use({
    async onRequest({ request }) {
      if (request.method !== 'GET') {
        await refresh()
        if (formKey.value) request.headers.set('x-form-key', formKey.value)
      }
      return request
    },
    onError: () => unreachable(),
  })
  return api
}
