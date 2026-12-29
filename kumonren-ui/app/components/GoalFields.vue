<script setup lang="ts">
import { t } from '~/utils/i18n'
const draft = defineModel<PlanDraft>({ required: true })
</script>

<template>
  <div class="space-y-3">
    <UFormField :label="t('admin.criterion')" required>
      <UTextarea
        v-model="draft.criterion"
        :aria-label="t('admin.criterion')"
        :placeholder="t('admin.criterionHint')"
        class="w-full"
      />
    </UFormField>
    <UFormField :label="t('admin.checkCommand')" :help="t('admin.checkHint')">
      <UInput v-model="draft.command" :aria-label="t('admin.checkCommand')" class="w-full" />
    </UFormField>
    <div class="grid gap-3 sm:grid-cols-3">
      <UFormField :label="t('admin.cycleLimit')">
        <UInput v-model="draft.cycles" :aria-label="t('admin.cycleLimit')" inputmode="numeric" />
      </UFormField>
      <UFormField :label="t('admin.budget')" :help="t('admin.optional')">
        <UInput v-model="draft.budget" :aria-label="t('admin.budget')" inputmode="decimal" />
      </UFormField>
      <UFormField :label="t('admin.deadline')" :help="t('admin.localTime')">
        <UInput v-model="draft.deadline" :aria-label="t('admin.deadline')" type="datetime-local" />
      </UFormField>
    </div>
  </div>
</template>
