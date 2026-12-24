/** The answer that `load` waits for now. */
let loading: Promise<void> | undefined

/** Who is signed in, and the form key that every change needs. The cookie is the
 * one of the current pages of the hub, so signing in happens there. */
export function useSession() {
  const state = useState<'loading' | 'in' | 'out' | 'failed'>('session', () => 'loading')
  const me = useState<{ id: string; name: string } | null>('me', () => null)
  /** Whether they decide who enters. */
  const administrator = useState('administrator', () => false)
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
      administrator.value = data.administrator
    }
    return response.status
  }

  async function read() {
    const status = await refresh()
    if (status === 200) state.value = 'in'
    else state.value = status === 401 ? 'out' : 'failed'
  }

  /** The layout and the page both need the session when the application opens:
   * they share one request. */
  function load(): Promise<void> {
    loading ??= read().finally(() => (loading = undefined))
    return loading
  }

  return { state, me, administrator, formKey, load, refresh }
}
