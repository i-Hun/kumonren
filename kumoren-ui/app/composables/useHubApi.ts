/** The client of the hub for the signed-in browser: a change carries the form
 * key of the session. */
export function useHubApi() {
  const { formKey } = useSession()
  const api = useApiClient({ baseUrl: window.location.origin })
  api.use({
    onRequest({ request }) {
      if (request.method !== 'GET' && formKey.value) {
        request.headers.set('x-form-key', formKey.value)
      }
      return request
    },
  })
  return api
}
