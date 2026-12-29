<script setup lang="ts">
import { numberText, t } from '~/utils/i18n'

const { models, plan } = defineProps<{
  models: CardModels
  plan: NonNullable<BoardAdapter['plan']>
}>()
const emit = defineEmits<{ answered: [] }>()
const { setting, problem } = models
const keys = retryKeys()
const open = ref(false)
const text = ref('')
const model = ref<string | null>(null)
const busy = ref(false)
const failure = shallowRef<Failure>()
const maxTasks = 50
const titles = computed(() =>
  text.value
    .split('\n')
    .map((line) => line.trim())
    .filter(Boolean),
)
const ready = computed(() => titles.value.length > 0 && titles.value.length <= maxTasks)

async function add() {
  if (busy.value || !ready.value) return
  busy.value = true
  const request = {
    model: model.value,
    cards: titles.value.map((title) => ({ title, assignee: agent })),
  }
  const done = await plan(request, keys.of(request))
  keys.answered(request, done.ok ? 200 : done.status)
  if (done.ok) {
    text.value = ''
    model.value = null
    open.value = false
  } else if (done.code === 'invalid_model') await models.load()
  failure.value = done.ok ? undefined : done
  busy.value = false
  emit('answered')
}
</script>

<template>
  <UModal v-model:open="open" :title="t('cardModels.planTitle')" :dismissible="!busy">
    <UButton color="neutral" variant="outline" icon="i-lucide-plus" @click="models.load()">
      {{ t('cardModels.addPlan') }}
    </UButton>
    <template #body>
      <form class="space-y-4" @submit.prevent="add">
        <p>{{ t('cardModels.planHelp', { limit: numberText(maxTasks) }) }}</p>
        <UFormField :label="t('cardModels.taskTitles')">
          <UTextarea
            v-model="text"
            :aria-label="t('cardModels.taskTitles')"
            :rows="5"
            class="w-full"
            :disabled="busy"
          />
        </UFormField>
        <ErrorNote
          v-if="titles.length > maxTasks"
          :text="t('cardModels.planLimit', { limit: numberText(maxTasks) })"
        />
        <CardModelSelect
          v-if="setting"
          v-model="model"
          :models="setting.models"
          :inherit="setting.model ? inheritModel(setting) : t('cardModels.chooseLater')"
          :label="t('cardModels.planModel')"
          :disabled="busy"
        />
        <ErrorNote v-if="problem" :text="problem" />
        <ErrorNote v-else-if="failure" :text="problemText(failure)" />
        <UButton type="submit" :loading="busy" :disabled="!ready || !setting">{{
          t('cardModels.createPlan')
        }}</UButton>
      </form>
    </template>
  </UModal>
</template>
