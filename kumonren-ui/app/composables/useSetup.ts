import type { Setup } from '~/utils/setup'
import { readSetup, waitUntilLive } from '~/utils/setup'

interface SetupSnapshot {
  owner: string
  data: Setup | null
  problem: Failure | null
}

/** The setup of a personal installation, shared by the menu and the pages. */
export function useSetup() {
  const session = useSessionStore()
  const api = useHub()
  const owner = computed(() =>
    session.administrator && session.setupAvailable ? session.person?.id : undefined,
  )
  const available = computed(() => owner.value !== undefined)
  const snapshot = useState<SetupSnapshot | null>('setup', () => null)
  const forPage = computed(() =>
    snapshot.value?.owner === session.pagesOf ? snapshot.value : null,
  )
  const setup = computed(() => (available.value ? (forPage.value?.data ?? null) : null))
  const problem = computed(() => (available.value ? (forPage.value?.problem ?? null) : null))
  // Like the rest of the page, the forms stay mounted but hidden through expiry.
  const formSetup = computed(() => (session.person ? setup.value : (forPage.value?.data ?? null)))

  // One lifetime for all setup requests under this page's current access.
  const access = shallowRef(available.value ? new AbortController() : undefined)
  const captureAccess = () => (available.value ? access.value?.signal : undefined)
  watch(
    [owner, () => session.pagesOf, () => session.formKey],
    () => {
      access.value?.abort()
      access.value = available.value ? new AbortController() : undefined
      if (snapshot.value?.owner !== session.pagesOf) snapshot.value = null
    },
    { flush: 'sync' },
  )
  onScopeDispose(() => access.value?.abort())

  async function load() {
    const person = owner.value
    const signal = captureAccess()
    if (person === undefined || !signal) {
      if (session.person) snapshot.value = null
      else if (forPage.value) forPage.value.problem = null
      return
    }
    const answer = await readSetup(api, signal)
    if (signal.aborted) return
    if (answer.ok) snapshot.value = { owner: person, data: answer.data, problem: null }
    else if (answer.status === 404) snapshot.value = null
    else snapshot.value = { owner: person, data: forPage.value?.data ?? null, problem: answer }
  }
  onMounted(load)
  watch(
    [owner, () => session.person?.id, () => session.formKey],
    ([currentOwner, person], [previousOwner, previousPerson]) => {
      if (
        currentOwner !== previousOwner ||
        person !== previousPerson ||
        (currentOwner !== undefined && setup.value === null)
      ) {
        void load()
      }
    },
  )

  async function waitForLiveSetup(revision: number, signal: AbortSignal) {
    const person = owner.value
    if (person === undefined || signal.aborted) return false
    const found = await waitUntilLive(
      () =>
        signal.aborted
          ? null
          : readSetup(api, signal).then((answer) => (answer.ok ? answer.data : null)),
      revision,
    )
    if (signal.aborted || !found) return false
    snapshot.value = { owner: person, data: found, problem: null }
    return true
  }

  return { setup, formSetup, problem, load, available, captureAccess, waitForLiveSetup }
}
