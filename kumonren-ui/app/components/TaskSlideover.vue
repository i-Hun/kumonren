<script setup lang="ts">
import { t } from '~/utils/i18n'
const {
  board,
  task = undefined,
  snapshot = undefined,
} = defineProps<{
  board: BoardAdapter
  task?: BoardCard
  draft?: boolean
  snapshot?: BoardCard[]
}>()
const emit = defineEmits<{ close: []; answered: [] }>()
function missing() {
  emit('close')
  emit('answered')
}
</script>

<template>
  <USlideover
    open
    :title="task?.title ?? (draft ? t('personalBoard.addToDrafts') : t('boards.addToTodo'))"
    :ui="{ content: 'max-w-talk bg-default', title: 'text-lg wrap-anywhere' }"
    @update:open="!$event && emit('close')"
  >
    <template #body>
      <template v-if="task">
        <p v-if="$slots.metadata" class="mb-2 text-sm wrap-anywhere text-muted empty:hidden">
          <slot name="metadata" />
        </p>
        <ULink :to="board.taskPath(task.id)" class="mb-4 inline-block">{{
          t('boards.openTaskPage')
        }}</ULink>
        <TaskContent
          :id="task.id"
          :key="task.id"
          :board="board"
          :snapshot="snapshot"
          @answered="emit('answered')"
          @missing="missing"
        />
      </template>
      <slot v-else />
    </template>
  </USlideover>
</template>
