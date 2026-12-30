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

  async function readProfiles(unattended: boolean, confirm?: (teams: Teams) => void) {
    if (!session.person) return
    pending?.controller.abort()
    const controller = new AbortController()
    const { signal } = controller
    const done = (async () => {
      const answer = await outcome(
        api.GET('/api/v1/team-profiles', {
          signal,
          headers: unattended ? { 'x-unattended': '1' } : {},
        }),
      )
      if (signal.aborted) return
      pending = undefined
      if (answer.ok) {
        confirm?.(answer.data.teams)
        profiles.value = answer.data.teams
        loaded.value = true
      }
    })()
    pending = { controller, done }
    await done
  }

  function refresh() {
    return readProfiles(false)
  }

  /** Forget this membership and discard any read started before its denial. */
  function revoke(team: string, recheck?: { unattended: boolean; confirmed: () => void }) {
    pending?.controller.abort()
    pending = undefined
    profiles.value = profiles.value.filter(({ slug }) => slug !== team)
    if (recheck) {
      void readProfiles(recheck.unattended, (teams) => {
        if (teams.some(({ slug }) => slug === team)) recheck.confirmed()
      })
    }
  }

  async function load() {
    if (pending) await pending.done
    else if (!loaded.value) await refresh()
  }

  return { profiles, loaded, load, refresh, revoke }
})

/** Display names and marks are shared by the two menus and by team settings. */
export function useTeamProfiles() {
  const store = useTeamProfilesStore()
  const { profiles, loaded } = storeToRefs(store)
  return { profiles, loaded, load: store.load, refresh: store.refresh, revoke: store.revoke }
}
