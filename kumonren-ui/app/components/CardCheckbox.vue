<script setup lang="ts">
import { t } from '~/utils/i18n'

defineProps<{ task: BoardCard; describedby?: string }>()
const selection = useBoardSelection()
</script>

<template>
  <!-- Above the link that covers the card or the row: a press here never opens it. -->
  <label
    v-if="selection"
    class="relative z-10 grid size-7 shrink-0 cursor-pointer place-items-center"
  >
    <UCheckbox
      :model-value="selection.has(task.id)"
      :aria-label="t('boardTools.selectCard', { title: task.title })"
      :aria-describedby="describedby"
      :disabled="selection.busy.value"
      @update:model-value="selection.toggle(task.id, $event === true)"
    />
  </label>
</template>
