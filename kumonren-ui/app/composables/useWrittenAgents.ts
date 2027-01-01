import type { WrittenAgent } from '~/types/chat'
import { useUnattended } from '~/composables/useUnattended'

/** The hub decides for one person and one conversation scope at a time. */
export function useWrittenAgents(team: () => string | null) {
  const session = useSessionStore()
  const api = useHub()
  const cards = shallowRef<WrittenAgent[]>()
  const invokable = computed(() => cards.value?.filter((one) => one.may_invoke) ?? [])
  const failure = shallowRef<Failure>()
  const problem = computed(() => failure.value && problemText(failure.value))
  const revision = ref(0)
  const unattended = useUnattended()
  /** The next reading is asked for, and not one that follows from the page. */
  let asked = false

  watch(
    [team, () => session.person, revision],
    async ([scope, person], _, onCleanup) => {
      cards.value = undefined
      failure.value = undefined
      const headers = asked ? {} : unattended()
      asked = false
      if (!person) return
      // Even a return to the same team needs a fresh decision.
      let current = true
      onCleanup(() => (current = false))
      const query = scope === null ? {} : { team: scope }
      const read = await outcome(api.GET('/api/v1/written-agents', { params: { query }, headers }))
      if (!current) return
      if (read.ok) cards.value = read.data.agents
      else failure.value = read
    },
    { immediate: true },
  )

  function reload() {
    asked = true
    revision.value++
  }

  return { cards, invokable, problem, reload }
}
