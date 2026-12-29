<script setup lang="ts">
import { t } from '~/utils/i18n'
import { delegationModes, delegationOf, type DelegationMode } from '~/utils/agentFile'

/** An agent is one file, so there is nothing to name, add or remove. */
const files = defineModel<{ path: string; text: string }[]>({ required: true })

const delegation = computed(() => {
  const agent = files.value.find((file) => file.path === 'AGENT.md')
  return agent && delegationOf(agent.text)
})

const labels: Record<DelegationMode, () => string> = {
  disabled: () => t('library.disabledMode'),
  auto: () => t('library.autoMode'),
  prefer: () => t('library.preferMode'),
  orchestrator: () => t('library.orchestratorMode'),
}
const modes = computed(() => delegationModes.map((value) => ({ label: labels[value](), value })))
const help: Record<DelegationMode, () => string> = {
  disabled: () => t('library.disabledHelp'),
  auto: () => t('library.autoHelp'),
  prefer: () => t('library.preferHelp'),
  orchestrator: () => t('library.orchestratorHelp'),
}

function choose(index: number, mode: DelegationMode) {
  if (delegation.value) write(index, delegation.value.changed(mode))
}

function write(index: number, text: string) {
  files.value = files.value.map((file, other) => (other === index ? { ...file, text } : file))
}
</script>

<template>
  <div class="space-y-4">
    <div v-for="(file, index) in files" :key="file.path" class="space-y-2">
      <template v-if="file.path === 'AGENT.md'">
        <UFormField
          v-if="delegation"
          :label="t('library.delegation')"
          :help="help[delegation.mode]()"
        >
          <USelect
            :model-value="delegation.mode"
            :items="modes"
            :aria-label="t('library.delegation')"
            class="min-w-48"
            @update:model-value="choose(index, $event)"
          />
        </UFormField>
        <p v-else class="text-sm text-muted">
          {{ t('library.editDelegation') }}
        </p>
      </template>
      <h2 class="font-mono text-xs text-muted">{{ file.path }}</h2>
      <UTextarea
        :model-value="file.text"
        :aria-label="t('library.textOf', { path: file.path })"
        :rows="18"
        class="w-full font-mono"
        @update:model-value="write(index, String($event))"
      />
    </div>
  </div>
</template>
