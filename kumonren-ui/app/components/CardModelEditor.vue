<script setup lang="ts">
import { t } from '~/utils/i18n'

const { source, task, leaseExpired } = defineProps<{
  source: CardModels
  task: Pick<BoardCard, 'id' | 'model' | 'model_source' | 'revision' | 'status'>
  leaseExpired?: boolean
}>()
const emit = defineEmits<{ answered: []; pending: [value: boolean] }>()
const { setting, problem } = source
const expired = computed(() => task.status === 'running' && leaseExpired)
const editable = computed(() => task.status === 'ready' || task.status === 'todo' || expired.value)
const choice = computed(() => (task.model_source === 'card' ? task.model : null))
const draft = ref<string | null>(choice.value)
const busy = ref(false)
const failure = shallowRef<Failure>()
const changed = computed(() => draft.value !== choice.value)
watch([choice, () => task.revision, editable], () => {
  draft.value = choice.value
  failure.value = undefined
})
watch([changed, busy], () => emit('pending', changed.value || busy.value))

async function save() {
  if (busy.value || !editable.value || !changed.value) return
  busy.value = true
  const done = await source.choose(task.id, { revision: task.revision, model: draft.value })
  failure.value = done.ok ? undefined : done
  busy.value = false
  emit('answered')
}
</script>

<template>
  <div class="space-y-2">
    <CardModelLabel :task="task" />
    <template v-if="editable">
      <p v-if="expired" class="text-sm text-muted">
        {{ t('cardModels.expired') }}
      </p>
      <ErrorNote v-if="problem" :text="problem" />
      <form v-else-if="setting" class="space-y-2" @submit.prevent="save">
        <CardModelSelect
          v-model="draft"
          :label="t('cardModels.cardModel')"
          :models="setting.models"
          :inherit="inheritModel(setting)"
          :disabled="busy"
        />
        <p v-if="!task.model" class="text-sm text-muted">{{ missingCardModel() }}</p>
        <ErrorNote
          v-else-if="task.model_source !== 'card' && !setting.models.includes(task.model)"
          :text="modelUnavailable()"
        />
        <ErrorNote v-if="failure" :text="problemText(failure)" />
        <UButton
          v-if="changed"
          type="submit"
          :loading="busy"
          :disabled="draft !== null && !setting.models.includes(draft)"
        >
          {{ t('cardModels.saveModel') }}
        </UButton>
      </form>
    </template>
  </div>
</template>
