<script setup lang="ts">
import { t, language } from '~/utils/i18n'
/** The limits that stop the person, or will soon. */
const { spend } = useSpend()

type Warning = NonNullable<typeof spend.value>['warnings'][number]

function words({ limit, team, period, state }: Warning): string {
  const key = limit === 'installation' ? limit : `${limit}_${period}`
  const label = t(`spend.${key}`, { team })
  const heading = label[0]!.toUpperCase() + label.slice(1)
  if (state === 'near') return t('spend.warning', { whose: language() === 'ru' ? heading : label })
  return t(`spend.blocked_${period}`, {
    whose: heading,
    who: t(limit === 'installation' ? 'spend.operator' : 'spend.admin'),
  })
}
</script>

<template>
  <ul v-if="spend?.warnings.length" :aria-label="t('spend.limits')" class="space-y-2">
    <li
      v-for="warning in spend.warnings"
      :key="`${warning.limit}/${warning.team}/${warning.period}`"
    >
      <UAlert
        :color="warning.state === 'reached' ? 'error' : 'neutral'"
        variant="outline"
        icon="i-lucide-triangle-alert"
        :description="words(warning)"
      />
    </li>
  </ul>
</template>
