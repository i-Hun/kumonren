<script setup lang="ts">
import TeamLimit from '~/components/TeamLimit.vue'
import TeamMark from '~/components/TeamMark.vue'
import type { components } from '~/types/api'
import { t } from '~/utils/i18n'
import { teamAvailability, teamPath, teamWikiSettingsPath } from '~/utils/teamSpace'

definePageMeta({ key: (route) => String(route.params.team) })

const team = String(useRoute().params.team)
const router = useRouter()
const session = useSessionStore()
const api = useHub()
const { spend } = useSpend()
const { settings } = useWiki()
const profile = shallowRef<components['schemas']['TeamProfile']>()
const problem = shallowRef<() => string>()
const destinations = [
  ['conversations', 'i-lucide-messages-square', 'shell.conversations'],
  ['board', 'i-lucide-columns-3', 'shell.board'],
  ['agents', 'i-lucide-bot', 'shell.agents'],
  ['skills', 'i-lucide-blocks', 'shell.skills'],
  ['wiki', 'i-lucide-book-open', 'shell.wiki'],
  ['schedules', 'i-lucide-calendar-clock', 'shell.schedules'],
  ['spend', 'i-lucide-chart-no-axes-column', 'shell.spend'],
] as const
const availability = computed(() => teamAvailability(team, spend.value?.teams, settings.value))
const visibleDestinations = computed(() =>
  destinations.filter(([destination]) =>
    destination === 'wiki' || destination === 'spend' ? availability.value[destination] : true,
  ),
)

let reading = 0
onBeforeUnmount(() => reading++)
useWhenSignedIn(async () => {
  const now = ++reading
  const person = session.person?.id
  profile.value = undefined
  problem.value = undefined
  const read = await outcome(
    api.GET('/api/v1/teams/{team}/profile', { params: { path: { team } } }),
  )
  if (now !== reading || person !== session.person?.id) return
  if (read.ok) {
    profile.value = read.data
    return
  }
  if (read.status === 404) {
    const roster = await outcome(
      api.GET('/api/v1/teams/{team}/members', { params: { path: { team } } }),
    )
    if (now !== reading || person !== session.person?.id) return
    if (roster.ok) {
      await router.replace(teamPath(team, 'members'))
      return
    }
  }
  problem.value = () => problemText(read)
})
</script>

<template>
  <ScrollPage :title="profile?.name ?? t('boards.teamName', { team })">
    <template v-if="profile" #mark><TeamMark :mark="profile.mark" /></template>
    <ErrorNote v-if="problem" :text="problem()" />
    <p v-else-if="!profile" class="text-sm text-muted">{{ t('shell.loading') }}</p>
    <template v-else>
      <nav :aria-label="profile.name">
        <ul class="divide-y divide-default border-y border-default">
          <li v-for="[destination, icon, label] in visibleDestinations" :key="destination">
            <NuxtLink
              :to="teamPath(team, destination)"
              class="flex items-center gap-3 px-2 py-2.5 text-sm font-semibold text-highlighted hover:bg-elevated"
            >
              <UIcon :name="icon" class="size-4.5 shrink-0 text-lead" />
              {{ t(label) }}
              <UIcon name="i-lucide-chevron-right" class="ml-auto size-4 shrink-0 text-muted" />
            </NuxtLink>
          </li>
        </ul>
      </nav>
      <p v-if="availability.wikiSettings || profile.may_edit" class="flex flex-wrap gap-3">
        <ULink
          v-if="availability.wikiSettings"
          :to="teamWikiSettingsPath(team)"
          class="inline-flex gap-2"
        >
          <UIcon name="i-lucide-settings" class="size-4.5" />
          {{ t('shell.wikiSettings') }}
        </ULink>
        <ULink v-if="profile.may_edit" :to="teamPath(team, 'members')" class="inline-flex gap-2">
          <UIcon name="i-lucide-settings" class="size-4.5" />
          {{ t('shell.teamMembers') }}
        </ULink>
      </p>
      <TeamLimit :team="team" />
    </template>
  </ScrollPage>
</template>
