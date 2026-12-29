<script setup lang="ts">
import { t } from '~/utils/i18n'

const {
  at = undefined,
  task,
  problem = '',
} = defineProps<{
  at?: number
  task: BoardCard
  problem?: string
}>()
defineEmits<{ confirm: []; cancel: [] }>()
</script>

<template>
  <div class="space-y-3">
    <p v-if="at !== undefined">
      {{ t('library.scheduleConfirm', { time: timeText(at) }) }}
    </p>
    <p v-else>{{ problem ? t('boards.startBudget') : t('library.startNow') }}</p>
    <CardModelLabel :task="task" />
    <ErrorNote v-if="problem" :text="t('boards.changeModel', { problem })" />
    <div class="flex flex-wrap gap-2">
      <UButton :disabled="!!problem" @click="$emit('confirm')">{{
        at === undefined ? t('library.startAgent') : t('library.scheduleAgent')
      }}</UButton>
      <UButton color="neutral" variant="outline" @click="$emit('cancel')">{{
        t('library.cancel')
      }}</UButton>
    </div>
  </div>
</template>
