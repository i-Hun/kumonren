<script setup lang="ts">
import type { components } from '~/types/api'

type Cycle = components['schemas']['Cycle']

const props = defineProps<{ cycles: Cycle[]; cost: number }>()

// A card that was unblocked and started again counts its cycles from 1.
const several = computed(() => new Set(props.cycles.map((one) => one.revision)).size > 1)

const verdicts: Record<NonNullable<Cycle['verdict']>, string> = {
  passed: 'passed',
  failed: 'failed',
  unreadable: 'unreadable verdict',
  judge_failed: 'the judge failed',
  check_missing: 'no result of the check',
}
</script>

<template>
  <PageSection title="Cycles">
    <p class="text-sm text-muted">Total cost: {{ dollars(cost) }}</p>
    <p v-if="!cycles.length">No cycle yet.</p>
    <div v-if="cycles.length" class="divide-y divide-default border-y border-default">
      <article v-for="one in cycles" :key="`${one.revision}/${one.cycle}`" class="space-y-1 py-2.5">
        <h3 class="flex items-center gap-2 font-semibold">
          Cycle {{ one.cycle }}<template v-if="several">, attempt {{ one.revision }}</template>
          <UBadge>
            {{ one.verdict === null ? 'not checked yet' : verdicts[one.verdict] }}
          </UBadge>
        </h3>
        <p v-if="one.gaps" class="wrap-anywhere whitespace-pre-wrap">{{ one.gaps }}</p>
        <p v-if="!one.gaps && one.exit_code !== null" class="text-sm text-muted">
          Exit code {{ one.exit_code }}
        </p>
        <details v-if="one.output" class="text-sm">
          <summary class="cursor-pointer text-muted">Output</summary>
          <pre class="wrap-anywhere whitespace-pre-wrap">{{ one.output }}</pre>
        </details>
        <p class="text-sm text-muted">Cost: {{ dollars(one.cost_micro) }}</p>
      </article>
    </div>
  </PageSection>
</template>
