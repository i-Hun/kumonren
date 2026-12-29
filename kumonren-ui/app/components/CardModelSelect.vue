<script setup lang="ts">
import { t } from '~/utils/i18n'

const { label, models, inherit, disabled } = defineProps<{
  label: string
  models: string[]
  inherit: string
  disabled?: boolean
}>()
const model = defineModel<string | null>({ required: true })
const items = computed(() => [
  { label: inherit, value: null },
  ...models.map((name) => ({ label: name, value: name })),
])
</script>

<template>
  <UFormField :label="label">
    <USelect
      v-model.nullable="model"
      :items="items"
      :aria-label="label"
      :placeholder="model ?? inherit"
      :disabled="disabled"
      class="w-full"
    />
    <p v-if="!models.length" class="mt-1 text-sm text-muted">
      {{ t('cardModels.empty') }}
    </p>
    <ErrorNote v-else-if="model && !models.includes(model)" :text="modelUnavailable()" />
  </UFormField>
</template>
