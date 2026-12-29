<script setup lang="ts">
import { t } from '~/utils/i18n'
const {
  task,
  action,
  setting = undefined,
} = defineProps<{
  task: BoardCard
  action: LaneAction
  setting?: ModelSetting
}>()
const emit = defineEmits<{ cancel: []; confirm: [text: string] }>()
const text = ref('')
const field = computed(() => (action === 'finish' ? t('boards.result') : t('boards.note')))
</script>

<template>
  <UModal
    open
    :title="`${moveLabels[action]}: ${task.title}`"
    :ui="{ title: 'wrap-anywhere' }"
    @update:open="!$event && emit('cancel')"
  >
    <template #body>
      <AgentStart
        v-if="action === 'start'"
        :task="task"
        :problem="startProblem(task, setting)"
        @confirm="emit('confirm', '')"
        @cancel="emit('cancel')"
      />
      <form v-else class="space-y-3" @submit.prevent="text.trim() && emit('confirm', text)">
        <UFormField :label="field" required>
          <UTextarea v-model="text" autofocus required class="w-full" />
        </UFormField>
        <div class="flex gap-2">
          <UButton type="submit" :disabled="!text.trim()">{{ moveLabels[action] }}</UButton>
          <UButton color="neutral" variant="outline" @click="emit('cancel')">{{
            t('boards.cancel')
          }}</UButton>
        </div>
      </form>
    </template>
  </UModal>
</template>
