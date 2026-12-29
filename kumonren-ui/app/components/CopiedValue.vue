<script setup lang="ts">
import { t } from '~/utils/i18n'
/** A value that is shown to be copied into another program. */
const { label, value } = defineProps<{ label: string; value: string }>()

const copied = ref(false)
const refused = ref(false)
watch(
  () => value,
  () => (copied.value = refused.value = false),
)

async function copy() {
  try {
    await navigator.clipboard.writeText(value)
    copied.value = true
  } catch {
    refused.value = true
  }
}
</script>

<template>
  <div class="space-y-1">
    <div class="flex gap-2">
      <UInput :model-value="value" readonly :aria-label="label" class="grow font-mono" />
      <UButton icon="i-lucide-copy" :aria-label="t('shell.copyLabel', { label })" @click="copy">
        {{ copied ? t('shell.copied') : t('shell.copy') }}
      </UButton>
    </div>
    <ErrorNote v-if="refused" :text="t('shell.noCopy')" />
  </div>
</template>
