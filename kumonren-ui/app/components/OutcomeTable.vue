<script setup lang="ts">
import { t, language, numberText } from '~/utils/i18n'
import type { components } from '~/types/api'

type Month = components['schemas']['OutcomeMonth']
defineProps<{ report: Month; baseline: Month }>()

function elapsed(seconds: number): string {
  const hours = Math.floor(seconds / 3600)
  const minutes = Math.floor((seconds % 3600) / 60)
  const rest = seconds % 60
  return (
    [
      hours && t('boards.hours', { n: numberText(hours) }),
      minutes && t('boards.minutes', { n: numberText(minutes) }),
      rest && t('boards.seconds', { n: numberText(rest) }),
    ]
      .filter(Boolean)
      .join(' ') || t('boards.seconds', { n: numberText(0) })
  )
}

function display(value: number | string | null | undefined) {
  return typeof value === 'number' ? numberText(value) : (value ?? t('boards.unavailable'))
}

function monthLabel(month: string) {
  if (language() === 'en') return month
  return new Date(`${month}-01T00:00:00Z`).toLocaleDateString(language(), {
    month: 'long',
    year: 'numeric',
    timeZone: 'UTC',
  })
}

const measures = computed<
  { label: string; value: (month: Month) => string | number | null | undefined }[]
>(() => [
  { label: t('boards.agentTasks'), value: (m) => m.agent_done },
  { label: t('boards.acceptedTasks'), value: (m) => m.accepted?.count },
  {
    label: t('boards.firstReview'),
    value: (m) =>
      m.accepted &&
      numberText(m.accepted.first_pass_share, { style: 'percent', maximumFractionDigits: 1 }),
  },
  { label: t('boards.sentBackCount'), value: (m) => m.accepted?.send_backs },
  {
    label: t('boards.acceptanceTime'),
    value: (m) => m.accepted && elapsed(m.accepted.mean_seconds),
  },
  {
    label: t('boards.acceptanceCost'),
    value: (m) =>
      m.accepted?.mean_cost_micro == null ? null : dollars(m.accepted.mean_cost_micro),
  },
  { label: t('boards.humanTasks'), value: (m) => m.human?.count },
  {
    label: t('boards.humanTime'),
    value: (m) => m.human && elapsed(m.human.mean_seconds),
  },
])
</script>

<template>
  <table :aria-label="t('boards.outcomes')" class="w-full text-right text-sm tabular-nums">
    <thead class="text-highlighted">
      <tr>
        <th scope="col" class="py-2 text-left font-semibold">{{ t('boards.measure') }}</th>
        <th scope="col" class="pl-2 font-semibold">
          {{ t('boards.reportHeader', { month: monthLabel(report.month) }) }}
        </th>
        <th scope="col" class="pl-2 font-semibold">
          {{ t('boards.baselineHeader', { month: monthLabel(baseline.month) }) }}
        </th>
      </tr>
    </thead>
    <tbody class="divide-y divide-default border-y border-default">
      <tr v-for="measure in measures" :key="measure.label">
        <th scope="row" class="py-2 text-left font-medium">{{ measure.label }}</th>
        <td class="pl-2">{{ display(measure.value(report)) }}</td>
        <td class="pl-2">{{ display(measure.value(baseline)) }}</td>
      </tr>
    </tbody>
  </table>
  <p class="max-w-prose text-sm text-muted">
    {{ t('boards.outcomesExplanation') }}
  </p>
</template>
