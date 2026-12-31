<script setup lang="ts">
import LimitSelect from '~/components/LimitSelect.vue'
import type { BoardDetail } from '~/composables/useTeamBoard'
import { limitName, type Limit } from '~/utils/autonomy'
import { t } from '~/utils/i18n'

const { board, task, limits } = defineProps<{
  board: BoardAdapter
  task: BoardCard
  limits: NonNullable<BoardDetail['autonomy']>
}>()
defineEmits<{ answered: [] }>()
const api = useHub()
const closed = computed(() => task.status === 'done' || task.status === 'cancelled')
const about = computed(() => limits.asks.map((id) => t(`autonomy.aspects.${id}.title`)).join(', '))

function save(level: Limit | null) {
  const body = { level }
  if (board.personal)
    return outcome(
      api.PUT('/api/v1/board/{task}/autonomy', { params: { path: { task: task.id } }, body }),
    )
  const path = { team: board.key.slice('team/'.length), task: task.id }
  return outcome(api.PUT('/api/v1/teams/{team}/board/{task}/autonomy', { params: { path }, body }))
}
</script>

<template>
  <div class="space-y-1 text-sm">
    <LimitSelect
      :limit="limits.card"
      :label="t('autonomy.limitCard')"
      :disabled="closed"
      :save="save"
      @answered="$emit('answered')"
    />
    <p v-if="limits.installation !== 'full'" class="text-muted">
      {{ t('autonomy.limitCompany', { limit: limitName(limits.installation) }) }}
    </p>
    <p v-if="limits.team" class="text-muted">
      {{ t('autonomy.limitTeam', { limit: limitName(limits.team) }) }}
    </p>
    <p v-if="limits.effective !== (limits.card ?? 'full')" class="text-muted">
      {{ t('autonomy.limitHolds', { limit: limitName(limits.effective) }) }}
    </p>
    <p v-if="about" class="text-muted">{{ t('autonomy.limitAsks', { about }) }}</p>
  </div>
</template>
