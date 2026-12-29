<script setup lang="ts">
import { numberText, t } from '~/utils/i18n'

const { plans, ask, busy } = defineProps<{
  plans: HeldPlan[]
  ask: boolean
  busy: boolean
}>()
const emit = defineEmits<{
  graph: []
  answer: [project: string, action: 'start' | 'discard']
  ask: [value: boolean]
}>()
const discarded = shallowRef<HeldPlan>()

function discard(project: string) {
  discarded.value = undefined
  emit('answer', project, 'discard')
}
</script>

<template>
  <div class="space-y-2 py-1">
    <USwitch
      :model-value="ask"
      :disabled="busy"
      :label="t('boards.askPlan')"
      @update:model-value="emit('ask', $event)"
    />
    <ul v-if="plans.length" :aria-label="t('boards.plansWaiting')" class="space-y-2">
      <UCard v-for="plan in plans" :key="plan.project" as="li">
        <div class="flex flex-wrap items-center gap-2">
          <p class="min-w-0 flex-1 wrap-anywhere">
            <span class="font-semibold text-highlighted">{{ plan.title }}</span>
            <span class="ml-2 text-sm text-muted">
              {{ t('boards.planCards', { n: numberText(plan.cards.length) }, plan.cards.length) }}
            </span>
          </p>
          <UButton
            color="neutral"
            variant="outline"
            icon="i-lucide-workflow"
            @click="emit('graph')"
            >{{ t('boards.showGraph') }}</UButton
          >
          <UButton :disabled="busy" @click="emit('answer', plan.project, 'start')">{{
            t('boards.startPlan')
          }}</UButton>
          <UButton color="neutral" variant="ghost" :disabled="busy" @click="discarded = plan">{{
            t('boards.discard')
          }}</UButton>
        </div>
      </UCard>
    </ul>
    <UModal
      :open="!!discarded"
      :title="t('boards.discardTitle', { title: discarded?.title ?? '' })"
      :ui="{ title: 'wrap-anywhere' }"
      @update:open="!$event && (discarded = undefined)"
    >
      <template #body>
        <div class="space-y-3">
          <p>{{ t('boards.discardBody') }}</p>
          <div class="flex gap-2">
            <UButton color="error" @click="discard(discarded!.project)">{{
              t('boards.discardPlan')
            }}</UButton>
            <UButton color="neutral" variant="outline" @click="discarded = undefined">{{
              t('boards.keepPlan')
            }}</UButton>
          </div>
        </div>
      </template>
    </UModal>
  </div>
</template>
