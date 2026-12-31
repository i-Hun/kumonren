<script setup lang="ts">
import { limitItems, limitName, type Limit } from '~/utils/autonomy'
import type { Outcome } from '~/utils/outcome'

/** A limit of a team or a card. The hub decides what holds. */
const { limit, label, disabled, save } = defineProps<{
  limit: Limit | null
  label: string
  disabled?: boolean
  save: (limit: Limit | null) => Promise<Outcome<unknown>>
}>()
const emit = defineEmits<{ answered: [] }>()
const busy = ref(false)
const problem = shallowRef<() => string>()

async function choose(word: unknown) {
  const item = limitItems.value.find((one) => one.value === word)
  if (!item || busy.value) return
  busy.value = true
  problem.value = undefined
  const answer = await save(item.value === 'none' ? null : item.value)
  busy.value = false
  if (answer.ok) emit('answered')
  else problem.value = () => problemText(answer)
}
</script>

<template>
  <div class="flex flex-wrap items-center gap-2 text-sm">
    <span class="text-muted">{{ label }}:</span>
    <span v-if="disabled" class="font-medium text-highlighted">{{ limitName(limit) }}</span>
    <USelect
      v-else
      :model-value="limit ?? 'none'"
      :items="limitItems"
      :disabled="busy"
      :aria-label="label"
      class="w-full sm:w-80"
      @update:model-value="choose"
    />
    <ErrorNote v-if="problem" :text="problem()" />
  </div>
</template>
