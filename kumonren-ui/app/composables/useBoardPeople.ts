import type { paths } from '~/types/api'
import { t } from '~/utils/i18n'

type Person =
  paths['/api/v1/teams/{team}/people']['get']['responses'][200]['content']['application/json']['people'][number]

/** What a board calls the people on its cards, and whom a card can be given to. */
export interface BoardPeople {
  /** The id of the reader. */
  me(): string | undefined
  /** The others who are in the team now. A personal board has none. */
  colleagues: Ref<{ value: string; label: string }[]>
  problem: Ref<string>
  nameOf(id: string): string
  load(idle?: boolean): Promise<void>
  /** Reads the names again when a card names somebody new. */
  cover(ids: (string | null | undefined)[]): void
}

export function useBoardPeople(team?: string): BoardPeople {
  const api = useHub()
  const session = useSessionStore()
  const people = shallowRef<Map<string, Person>>()
  const failure = shallowRef<Failure>()
  const problem = computed(() => (failure.value ? problemText(failure.value) : ''))
  // Whoever is gone stays unknown, and is not asked about twice.
  const unknown = new Set<string>()
  const named = new Set<string>()
  const me = () => session.person?.id
  const colleagues = computed(() =>
    [...(failure.value ? [] : (people.value?.values() ?? []))]
      .filter((one) => one.current && one.id !== me())
      .map((one) => ({ value: one.id, label: one.name })),
  )
  let pending: Promise<void> | undefined

  function load(idle = false): Promise<void> {
    if (team === undefined) return Promise.resolve()
    return (pending ??= outcome(
      api.GET('/api/v1/teams/{team}/people', {
        params: { path: { team } },
        headers: idle ? { 'x-unattended': '1' } : {},
      }),
    ).then((read) => {
      pending = undefined
      failure.value = read.ok ? undefined : read
      if (!read.ok) return
      people.value = new Map(read.data.people.map((one) => [one.id, one]))
      readNew(idle)
    }))
  }

  /** The cards may come before the names and after them. */
  function cover(ids: (string | null | undefined)[]) {
    for (const id of ids) if (id && !notPeople.has(id)) named.add(id)
    readNew()
  }

  function readNew(idle = true) {
    const known = people.value
    if (!known || pending || failure.value) return
    const added = [...named].filter((id) => !known.has(id) && !unknown.has(id))
    for (const id of added) unknown.add(id)
    if (added.length) void load(idle)
  }

  function nameOf(id: string) {
    if (id === me()) return session.person!.name
    const name = people.value?.get(id)?.name
    return name ?? (people.value ? t('library.formerUser') : t('boards.somebody'))
  }

  return { me, colleagues, problem, nameOf, load, cover }
}

/** Who else does something on a card, or has it. */
const notPeople = new Set(['agent', 'draft', 'hub', 'schedule', 'installation'])
