<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { components } from '~/types/api'

const props = defineProps<{
  board: BoardAdapter
  task: components['schemas']['BoardTaskWithBody']
  canEdit: boolean
  /** The settings of the check are part of the text, so only the title changes. */
  fixedBody?: boolean
}>()
const emit = defineEmits<{ answered: [] }>()
const { act, problem, busy } = useTaskAction(
  props.board,
  () => props.task.id,
  () => emit('answered'),
)
const draft = ref<components['schemas']['TaskEdit']>()
const marked = computed(() => !props.board.personal && hasEvidenceRequirement(props.task.body))

// Take a copy only when editing begins. A poll must not replace what was typed.
function begin() {
  const { title, body } = props.task
  draft.value = {
    title,
    body: marked.value ? body.slice(evidenceMarker.length).replace(/^\r?\n/, '') : body,
  }
  problem.value = undefined
}

async function save() {
  if (!props.canEdit || !draft.value?.title.trim()) return
  const { title, body } = draft.value
  const edit = {
    title,
    body: marked.value && !hasEvidenceRequirement(body) ? `${evidenceMarker}\n${body}` : body,
  }
  if ((await act({ edit })) && draft.value.title === title && draft.value.body === body)
    draft.value = undefined
}
</script>

<template>
  <form v-if="draft" class="space-y-3" @submit.prevent="save">
    <UFormField :label="t('boards.title')">
      <UInput
        v-model="draft.title"
        :aria-label="t('boards.title')"
        autofocus
        :readonly="!canEdit"
        class="w-full"
      />
    </UFormField>
    <UFormField
      v-if="!fixedBody"
      :label="t('boards.body')"
      :hint="marked ? t('boards.criteria') : undefined"
    >
      <UTextarea
        v-model="draft.body"
        :aria-label="t('boards.body')"
        :readonly="!canEdit"
        class="w-full"
      />
    </UFormField>
    <ErrorNote v-if="problem" :text="problem()" />
    <p v-if="!canEdit" role="status" class="text-sm text-muted">
      {{ t('boards.editClosed') }}
    </p>
    <div class="flex flex-wrap gap-2">
      <UButton v-if="canEdit" type="submit" :loading="busy" :disabled="!draft.title.trim()">
        {{ t('boards.saveTask') }}
      </UButton>
      <UButton color="neutral" variant="outline" :disabled="busy" @click="draft = undefined">
        {{ t('boards.cancelEdit') }}
      </UButton>
    </div>
  </form>
  <UButton v-else-if="canEdit" color="neutral" variant="outline" @click="begin">{{
    t('boards.editTask')
  }}</UButton>
</template>
