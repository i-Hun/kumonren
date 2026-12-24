/** Who is signed in, and the form key that every change needs. The cookie is the
 * one of the current pages of the hub, so signing in happens there. */
export function useSession() {
  const state = useState<'loading' | 'in' | 'out' | 'failed'>('session', () => 'loading')
  const me = useState<{ id: string; name: string } | null>('me', () => null)
  const formKey = useState<string | null>('form-key', () => null)

  async function load() {
    const api = useApiClient({ baseUrl: window.location.origin })
    const { data, response } = await api.GET('/api/v1/me')
    if (data) {
      me.value = data.person
      formKey.value = data.form_key
      state.value = 'in'
    } else {
      state.value = response.status === 401 ? 'out' : 'failed'
    }
  }

  return { state, me, formKey, load }
}
