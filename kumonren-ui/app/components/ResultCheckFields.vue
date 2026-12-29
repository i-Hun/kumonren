<script setup lang="ts">
import { t } from '~/utils/i18n'

const { offered, personal } = defineProps<{ offered: ResultChecks; personal: boolean }>()
const draft = defineModel<CheckDraft>({ required: true })

const by = computed({
  get: () => draft.value.by ?? offered.default,
  set: (chosen) => (draft.value.by = chosen),
})
const none = 'none'
const agents = computed(() => [
  { value: none, label: t('resultCheck.none') },
  ...offered.agents.map((name) => ({ value: name, label: name })),
])
const both = computed(() => !!draft.value.reviewer && !!draft.value.verifier)

/** Asking for evidence is a choice of a person, also where one checks anyway. */
function requireEvidence(wanted: boolean) {
  draft.value.by = 'person'
  draft.value.evidence = wanted
}
</script>

<template>
  <div class="space-y-3">
    <URadioGroup v-model="by" :legend="t('resultCheck.title')" :items="checkOptions(offered)" />
    <GoalFields v-if="by === 'automatic'" v-model="draft.goal" />
    <UCheckbox
      v-else-if="by === 'person' && !personal"
      :model-value="draft.evidence"
      :label="t('resultCheck.evidence')"
      :description="t('resultCheck.evidenceHelp')"
      @update:model-value="requireEvidence($event === true)"
    />
    <template v-else-if="by === 'agent'">
      <p class="text-sm text-muted">{{ t('resultCheck.bodyHelp') }}</p>
      <div class="grid gap-3 sm:grid-cols-2">
        <UFormField :label="t('resultCheck.reviewer')">
          <USelect
            :model-value="draft.reviewer || none"
            :aria-label="t('resultCheck.reviewer')"
            :items="agents"
            class="w-full"
            @update:model-value="draft.reviewer = $event === none ? '' : $event"
          />
        </UFormField>
        <UFormField
          v-if="!personal"
          :label="t('resultCheck.verifier')"
          :help="t('resultCheck.verifierHelp')"
        >
          <USelect
            :model-value="draft.verifier || none"
            :aria-label="t('resultCheck.verifier')"
            :items="agents"
            class="w-full"
            @update:model-value="draft.verifier = $event === none ? '' : $event"
          />
        </UFormField>
      </div>
      <div v-if="both" class="grid gap-3 sm:grid-cols-3">
        <UFormField :label="t('resultCheck.repo')" required>
          <UInput
            v-model="draft.repo"
            :aria-label="t('resultCheck.repo')"
            :placeholder="t('resultCheck.repoHint')"
          />
        </UFormField>
        <UFormField :label="t('resultCheck.pull')" required>
          <UInput v-model="draft.pull" :aria-label="t('resultCheck.pull')" inputmode="numeric" />
        </UFormField>
        <UFormField :label="t('resultCheck.head')" required>
          <UInput v-model="draft.head" :aria-label="t('resultCheck.head')" />
        </UFormField>
      </div>
      <UFormField :label="t('resultCheck.checks')" required>
        <UTextarea
          v-model="draft.checks"
          :aria-label="t('resultCheck.checks')"
          :placeholder="t('resultCheck.checksHint')"
          class="w-full"
        />
      </UFormField>
      <div class="grid gap-3 sm:grid-cols-3">
        <UFormField :label="t('resultCheck.attempts')" required>
          <UInput
            v-model="draft.attempts"
            :aria-label="t('resultCheck.attempts')"
            inputmode="numeric"
          />
        </UFormField>
        <UFormField :label="t('admin.budget')" required>
          <UInput v-model="draft.budget" :aria-label="t('admin.budget')" inputmode="decimal" />
        </UFormField>
        <UFormField :label="t('admin.deadline')" :help="t('boards.localTime')" required>
          <UInput
            v-model="draft.deadline"
            :aria-label="t('admin.deadline')"
            type="datetime-local"
          />
        </UFormField>
      </div>
      <UFormField
        v-if="personal"
        :label="t('resultCheck.artifact')"
        :help="t('resultCheck.artifactHelp')"
      >
        <UInput v-model="draft.artifact" :aria-label="t('resultCheck.artifact')" class="w-full" />
      </UFormField>
    </template>
  </div>
</template>
