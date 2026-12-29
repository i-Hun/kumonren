import type { WrittenAgent } from '~/types/chat'

/** The hub decides for one person and one conversation scope at a time. */
export function useWrittenAgents(team: () => string | null) {
  const session = useSessionStore()
  const api = useHub()
  const cards = shallowRef<WrittenAgent[]>()
  const invokable = computed(() => cards.value?.filter((one) => one.may_invoke) ?? [])
  const failure = shallowRef<Failure>()
  const problem = computed(() => failure.value && problemText(failure.value))
  const revision = ref(0)

  watch(
    [team, () => session.person, revision],
    async ([scope, person], _, onCleanup) => {
      cards.value = undefined
      failure.value = undefined
      if (!person) return
      // Even a return to the same team needs a fresh decision.
      let current = true
      onCleanup(() => (current = false))
      const query = scope === null ? {} : { team: scope }
      const read = await outcome(api.GET('/api/v1/written-agents', { params: { query } }))
      if (!current) return
      if (read.ok) cards.value = read.data.agents
      else failure.value = read
    },
    { immediate: true },
  )

  function reload() {
    revision.value++
  }

  return { cards, invokable, problem, reload }
}
