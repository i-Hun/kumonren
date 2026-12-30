import { defineStore, storeToRefs } from 'pinia'
import type { paths } from '~/types/api'

type Teams =
  paths['/api/v1/team-profiles']['get']['responses'][200]['content']['application/json']['teams']

const useTeamProfilesStore = defineStore('teamProfiles', () => {
  const session = useSessionStore()
  const api = useHub()
  const profiles = shallowRef<Teams>([])
  const loaded = ref(false)
  let pending: { controller: AbortController; done: Promise<void> } | undefined

  watch(
    () => session.person?.id,
    () => {
      pending?.controller.abort()
      pending = undefined
      loaded.value = false
      profiles.value = []
    },
    { flush: 'sync' },
  )

  async function refresh() {
    if (!session.person) return
    pending?.controller.abort()
    const controller = new AbortController()
    const { signal } = controller
    const done = (async () => {
      const answer = await outcome(api.GET('/api/v1/team-profiles', { signal }))
      if (signal.aborted) return
      pending = undefined
      if (answer.ok) {
        profiles.value = answer.data.teams
        loaded.value = true
      }
    })()
    pending = { controller, done }
    await done
  }

  async function load() {
    if (pending) await pending.done
    else if (!loaded.value) await refresh()
  }

  return { profiles, loaded, load, refresh }
})

/** Display names and marks are shared by the two menus and by team settings. */
export function useTeamProfiles() {
  const store = useTeamProfilesStore()
  const { profiles, loaded } = storeToRefs(store)
  return { profiles, loaded, load: store.load, refresh: store.refresh }
}
