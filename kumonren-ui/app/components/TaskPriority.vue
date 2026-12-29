<script setup lang="ts">
import { t } from '~/utils/i18n'
const props = defineProps<{ board: BoardAdapter; task: BoardCard }>()
const emit = defineEmits<{ answered: [] }>()
const { act, problem, busy } = useTaskAction(
  props.board,
  () => props.task.id,
  () => emit('answered'),
)
const closed = computed(() => props.task.status === 'done' || props.task.status === 'cancelled')
</script>

<template>
  <div class="flex flex-wrap items-center gap-2 text-sm">
    <span class="text-muted">{{ t('boardTools.priorityColon') }}</span>
    <USelect
      :model-value="task.priority"
      :items="priorityItems"
      :disabled="closed || busy"
      :aria-label="t('boardTools.priority')"
      class="w-32"
      @update:model-value="act({ action: 'priority', priority: $event as Priority })"
    />
    <ErrorNote v-if="problem" :text="problem()" />
  </div>
</template>
