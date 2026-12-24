/** Who is signed in, and the form key that every change needs. The cookie is the
 * one of the current pages of the hub, so signing in happens there. */
export function useSession() {
  const state = useState<'loading' | 'in' | 'out' | 'failed'>('session', () => 'loading')
  const me = useState<{ id: string; name: string } | null>('me', () => null)
  const formKey = useState<string | null>('form-key', () => null)

  /** Reads who is signed in now. A session that ended leaves the page as it
   * is, with whatever the person typed. */
  async function refresh(): Promise<number> {
    const api = useApiClient({ baseUrl: window.location.origin })
    api.use({ onError: () => unreachable() })
    const { data, response } = await api.GET('/api/v1/me')
    if (data) {
      me.value = data.person
      formKey.value = data.form_key
    }
    return response.status
  }

  async function load() {
    const status = await refresh()
    if (status === 200) state.value = 'in'
    else state.value = status === 401 ? 'out' : 'failed'
  }

  return { state, me, formKey, load, refresh }
}
