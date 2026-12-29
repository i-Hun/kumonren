<script setup lang="ts">
import { t } from '~/utils/i18n'

const { source } = defineProps<{ source: CardModels }>()
const emit = defineEmits<{ answered: [] }>()
const { setting, problem } = source
const open = ref(false)
const busy = ref(false)
const draft = ref<string | null>(null)
const failure = shallowRef<Failure>()

async function begin() {
  failure.value = undefined
  open.value = true
  busy.value = true
  await source.load()
  draft.value = setting.value?.model ?? null
  busy.value = false
}

async function save() {
  if (busy.value || !setting.value?.can_edit) return
  busy.value = true
  const done = await source.configure(draft.value)
  busy.value = false
  if (done.ok) open.value = false
  else failure.value = done
  emit('answered')
}
</script>

<template>
  <UButton color="neutral" variant="outline" icon="i-lucide-settings" @click="begin">
    {{ t('cardModels.boardModel') }}
  </UButton>
  <UModal v-model:open="open" :title="t('cardModels.boardModel')" :dismissible="!busy">
    <template #body>
      <div class="space-y-4">
        <p>{{ t('cardModels.boardHelp') }}</p>
        <p class="text-sm text-muted">{{ t('cardModels.inheritHelp') }}</p>
        <ErrorNote v-if="problem" :text="problem" />
        <template v-else-if="setting">
          <form v-if="setting.can_edit" class="space-y-4" @submit.prevent="save">
            <CardModelSelect
              v-model="draft"
              :label="t('cardModels.forBoard')"
              :inherit="t('cardModels.noSetting')"
              :models="setting.models"
              :disabled="busy"
            />
            <ErrorNote v-if="failure" :text="problemText(failure)" />
            <UButton
              type="submit"
              :loading="busy"
              :disabled="
                draft === setting.model || (draft !== null && !setting.models.includes(draft))
              "
            >
              {{ t('cardModels.saveSetting') }}
            </UButton>
          </form>
          <p v-else class="wrap-anywhere">
            {{ t('cardModels.readOnly', { model: setting.model ?? t('cardModels.noSetting') }) }}
          </p>
        </template>
        <p v-else role="status" class="text-muted">{{ t('boards.loading') }}</p>
      </div>
    </template>
  </UModal>
</template>
