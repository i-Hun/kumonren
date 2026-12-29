<script setup lang="ts">
import { t } from '~/utils/i18n'
const route = useRoute()
const team = String(route.params.team)
const board = useTeamBoard(team)
const agents = useAgents()
const teams = computed(() => agents.value?.teams ?? [])
useHead({ title: () => `${board.title} · Kumonren` })

async function openBoard(other: string) {
  await navigateTo({
    path: `/teams/${encodeURIComponent(other)}/board`,
    query: route.query,
    hash: route.hash,
  })
}
</script>

<template>
  <TaskBoard :key="board.key" :board="board">
    <template v-if="teams.length > 1" #action>
      <USelect
        :model-value="team"
        :items="teams"
        :aria-label="t('boards.team')"
        class="w-40"
        @update:model-value="openBoard"
      />
    </template>
  </TaskBoard>
</template>
