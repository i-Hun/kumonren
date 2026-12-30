<script setup lang="ts">
import { t } from '~/utils/i18n'
import { useSessionStore } from '~/stores/session'

const api = useHub()
const session = useSessionStore()
const path = '/api/v1/autonomy/delegation'
const saved = ref<number>()
const draft = ref<number>()
const busy = ref(false)
const refusal = ref('')

async function load() {
  const person = session.person?.id
  saved.value = undefined
  draft.value = undefined
  refusal.value = ''
  const answer = await outcome(api.GET(path))
  if (person !== session.person?.id) return
  if (answer.ok) saved.value = draft.value = answer.data.max_depth
  else refusal.value = problemText(answer)
}

const canSave = computed(() => {
  const depth = draft.value
  return (
    depth !== undefined &&
    depth !== saved.value &&
    Number.isInteger(depth) &&
    depth >= 0 &&
    depth <= 8
  )
})

async function save() {
  const depth = ([0, 1, 2, 3, 4, 5, 6, 7, 8] as const).find((value) => value === draft.value)
  if (busy.value || !canSave.value || depth === undefined) return
  const person = session.person?.id
  busy.value = true
  refusal.value = ''
  const answer = await outcome(api.PUT(path, { body: { max_depth: depth } }))
  busy.value = false
  if (person !== session.person?.id) return
  if (answer.ok) saved.value = depth
  else refusal.value = problemText(answer)
}

useWhenSignedIn(load)
</script>

<template>
  <PageSection :title="t('autonomy.delegationTitle')">
    <ErrorNote
      v-if="refusal"
      :text="refusal"
      :actions="saved === undefined ? [{ label: t('shell.retry'), onClick: load }] : undefined"
    />
    <form v-if="saved !== undefined" class="flex flex-wrap items-end gap-3" @submit.prevent="save">
      <UFormField :label="t('autonomy.delegationDepth')" :help="t('autonomy.delegationHelp')">
        <UInput
          v-model.number="draft"
          type="number"
          :min="0"
          :max="8"
          :step="1"
          :disabled="busy"
          required
        />
      </UFormField>
      <UButton type="submit" color="neutral" variant="outline" :disabled="!canSave" :loading="busy">
        {{ t('autonomy.delegationSave') }}
      </UButton>
    </form>
  </PageSection>
</template>
