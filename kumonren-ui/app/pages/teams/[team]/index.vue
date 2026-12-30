<script setup lang="ts">
import TeamMark from '~/components/TeamMark.vue'
import type { components } from '~/types/api'
import { t } from '~/utils/i18n'
import { teamPath } from '~/utils/teamSpace'

definePageMeta({ key: (route) => String(route.params.team) })

const team = String(useRoute().params.team)
const api = useHub()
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

useWhenSignedIn(async () => {
  profile.value = undefined
  problem.value = undefined
  const read = await outcome(
    api.GET('/api/v1/teams/{team}/profile', { params: { path: { team } } }),
  )
  if (read.ok) profile.value = read.data
  else problem.value = () => problemText(read)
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
          <li v-for="[destination, icon, label] in destinations" :key="destination">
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
      <ULink v-if="profile.may_edit" :to="teamPath(team, 'members')" class="inline-flex gap-2">
        <UIcon name="i-lucide-settings" class="size-4.5" />
        {{ t('shell.teamMembers') }}
      </ULink>
    </template>
  </ScrollPage>
</template>
