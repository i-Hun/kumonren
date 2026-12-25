<script setup lang="ts">
const draft = defineModel<PlanDraft>({ required: true })

const modes: { value: PlanDraft['mode']; label: string }[] = [
  { value: 'classic', label: 'Classic' },
  { value: 'goal', label: 'Goal' },
]
</script>

<template>
  <div class="space-y-3">
    <URadioGroup v-model="draft.mode" legend="Mode" orientation="horizontal" :items="modes" />
    <template v-if="draft.mode === 'goal'">
      <UFormField label="Criterion" required>
        <UTextarea
          v-model="draft.criterion"
          aria-label="Criterion"
          placeholder="What has to be true when it is done, such as: all import tests pass"
          class="w-full"
        />
      </UFormField>
      <UFormField label="Check command" help="Optional. Without one, a model judges the result.">
        <UInput v-model="draft.command" aria-label="Check command" class="w-full" />
      </UFormField>
      <div class="grid gap-3 sm:grid-cols-3">
        <UFormField label="Cycle limit">
          <UInput v-model="draft.cycles" aria-label="Cycle limit" inputmode="numeric" />
        </UFormField>
        <UFormField label="Budget in dollars" help="Optional">
          <UInput v-model="draft.budget" aria-label="Budget in dollars" inputmode="decimal" />
        </UFormField>
        <UFormField label="Deadline" help="Optional, your local time">
          <UInput v-model="draft.deadline" aria-label="Deadline" type="datetime-local" />
        </UFormField>
      </div>
    </template>
  </div>
</template>
