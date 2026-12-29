<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { paths } from '~/types/api'
import { invalidComparison } from '~/utils/outcome'

type Comparison =
  paths['/api/v1/spend/outcomes']['get']['responses'][200]['content']['application/json']

const props = defineProps<{ team: string }>()
const api = useHub()
const now = new Date()
const lastClosed = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), 0))
  .toISOString()
  .slice(0, 7)
const month = /^(?!0000)\d{4}-(0[1-9]|1[0-2])$/
const report = ref('')
const baseline = ref('')
const result = shallowRef<Comparison>()
const problem = shallowRef<() => string>()
const busy = ref(false)
const selection = computed(() => ({
  team: props.team,
  report: report.value,
  baseline: baseline.value,
}))

watch(selection, () => {
  result.value = undefined
  problem.value = undefined
  busy.value = false
})

async function compare() {
  if (busy.value) return
  const query = selection.value
  // Some browsers fall back to text fields for months.
  if (
    !month.test(query.report) ||
    !month.test(query.baseline) ||
    query.report > lastClosed ||
    query.baseline >= query.report
  ) {
    problem.value = invalidComparison
    return
  }
  busy.value = true
  problem.value = undefined
  result.value = undefined
  const read = await outcome(api.GET('/api/v1/spend/outcomes', { params: { query } }))
  // Returning to the same months makes a new selection, not the old request.
  if (query !== selection.value) return
  if (read.ok) result.value = read.data
  else problem.value = () => problemText(read)
  busy.value = false
}
</script>

<template>
  <PageSection :title="t('boards.outcomesFor', { team })">
    <p class="max-w-prose">
      {{ t('boards.outcomesHelp') }}
    </p>
    <form
      :aria-label="t('boards.compareOutcomes')"
      class="flex flex-wrap items-end gap-3"
      @submit.prevent="compare"
    >
      <UFormField :label="t('boards.reportMonth')" required>
        <UInput
          v-model="report"
          :aria-label="t('boards.reportMonth')"
          type="month"
          :max="lastClosed"
          required
        />
      </UFormField>
      <UFormField :label="t('boards.baselineMonth')" required>
        <UInput
          v-model="baseline"
          :aria-label="t('boards.baselineMonth')"
          type="month"
          :max="lastClosed"
          required
        />
      </UFormField>
      <UButton type="submit" :disabled="busy">{{ t('boards.compare') }}</UButton>
    </form>
    <p v-if="busy" role="status" class="text-muted">{{ t('boards.loading') }}</p>
    <OutcomeTable v-else-if="result" v-bind="result" />
    <ErrorNote v-else-if="problem" :text="problem()" />
  </PageSection>
</template>
