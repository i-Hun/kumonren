<script setup lang="ts">
import { t, numberText } from '~/utils/i18n'
import type { components } from '~/types/api'

type Cycle = components['schemas']['Cycle']

const props = defineProps<{ cycles: Cycle[]; cost: number }>()

// A card that was unblocked and started again counts its cycles from 1.
const several = computed(() => new Set(props.cycles.map((one) => one.revision)).size > 1)

const verdicts = computed(() => ({
  passed: t('boards.passed'),
  failed: t('boards.failed'),
  unreadable: t('boards.unreadable'),
  judge_failed: t('boards.judgeFailed'),
  check_missing: t('boards.checkMissing'),
}))
</script>

<template>
  <PageSection :title="t('boards.cycles')">
    <p class="text-sm text-muted">{{ t('boards.totalCost', { cost: dollars(cost) }) }}</p>
    <p v-if="!cycles.length">{{ t('boards.noCycles') }}</p>
    <div v-if="cycles.length" class="divide-y divide-default border-y border-default">
      <article v-for="one in cycles" :key="`${one.revision}/${one.cycle}`" class="space-y-1 py-2.5">
        <h3 class="flex items-center gap-2 font-semibold">
          {{
            several
              ? t('boards.cycleAttempt', {
                  n: numberText(one.cycle),
                  attempt: numberText(one.revision),
                })
              : t('boards.cycle', { n: numberText(one.cycle) })
          }}
          <UBadge>
            {{ one.verdict === null ? t('boards.notChecked') : verdicts[one.verdict] }}
          </UBadge>
        </h3>
        <p v-if="one.gaps" class="wrap-anywhere whitespace-pre-wrap">
          {{ one.verdict === 'judge_failed' ? reasonText(one.gaps) : one.gaps }}
        </p>
        <p v-if="!one.gaps && one.exit_code !== null" class="text-sm text-muted">
          {{ t('boards.exitCode', { code: numberText(one.exit_code) }) }}
        </p>
        <details v-if="one.output" class="text-sm">
          <summary class="cursor-pointer text-muted">{{ t('boards.output') }}</summary>
          <pre class="wrap-anywhere whitespace-pre-wrap">{{ one.output }}</pre>
        </details>
        <p class="text-sm text-muted">{{ t('boards.cost', { cost: dollars(one.cost_micro) }) }}</p>
      </article>
    </div>
  </PageSection>
</template>
