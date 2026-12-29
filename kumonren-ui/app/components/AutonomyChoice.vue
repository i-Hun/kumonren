<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { AspectValue } from '~/utils/autonomy'

/** Who decides: the person or the agent. */
defineProps<{ label: string; value: AspectValue }>()
const emit = defineEmits<{ chosen: [value: AspectValue] }>()

const items = computed(() => [
  { value: 'ask', label: t('autonomy.askMe') },
  { value: 'agent', label: t('autonomy.agentDecides') },
])
</script>

<template>
  <URadioGroup
    :model-value="value"
    :items="items"
    :aria-label="label"
    orientation="horizontal"
    indicator="hidden"
    :ui="{
      fieldset: 'grid grid-cols-2 gap-0 rounded-lg bg-accented p-0.75',
      item: 'cursor-pointer items-center justify-center rounded-md px-2 py-1.5 has-data-[state=checked]:bg-default has-data-[state=checked]:ring has-data-[state=checked]:ring-default sm:py-1',
      label: 'cursor-pointer whitespace-nowrap has-data-[state=checked]:font-semibold',
    }"
    @update:model-value="emit('chosen', $event as AspectValue)"
  />
</template>
