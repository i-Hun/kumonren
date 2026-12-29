<script setup lang="ts">
import { t } from '~/utils/i18n'
const draft = defineModel<PlanDraft>({ required: true })

const modes = computed<{ value: PlanDraft['mode']; label: string }[]>(() => [
  { value: 'classic', label: t('admin.classic') },
  { value: 'goal', label: t('admin.goal') },
])
</script>

<template>
  <div class="space-y-3">
    <URadioGroup
      v-model="draft.mode"
      :legend="t('admin.mode')"
      orientation="horizontal"
      :items="modes"
    />
    <GoalFields v-if="draft.mode === 'goal'" v-model="draft" />
  </div>
</template>
