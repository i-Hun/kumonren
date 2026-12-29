<script setup lang="ts">
import { t } from '~/utils/i18n'

const { task, setting = undefined } = defineProps<{
  task: Pick<BoardCard, 'model' | 'model_source' | 'status'>
  setting?: ModelSetting
  compact?: boolean
}>()
const sources = {
  card: 'cardModels.fromCard',
  chat: 'cardModels.fromChat',
  setting: 'cardModels.fromSetting',
}
const label = computed(() => {
  if (!task.model) return t('cardModels.none')
  return task.model_source ? t(sources[task.model_source], { model: task.model }) : task.model
})
</script>

<template>
  <span
    class="block text-muted"
    :class="compact ? 'truncate text-xs' : 'text-sm wrap-anywhere'"
    :title="compact ? label : undefined"
  >
    {{ label }}
    <span
      v-if="
        setting &&
        task.model &&
        (task.status === 'ready' || task.status === 'todo') &&
        !setting.models.includes(task.model)
      "
      class="block text-error"
    >
      {{ t('cardModels.unavailable') }}
    </span>
  </span>
</template>
