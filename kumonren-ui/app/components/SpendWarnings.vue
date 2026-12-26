<script setup lang="ts">
/** The limits that stop the person, or will soon. */
const { spend } = useSpend()

type Warning = NonNullable<typeof spend.value>['warnings'][number]

function words({ limit, team, state }: Warning): string {
  const whose = {
    own: 'your spending limit',
    team: `the spending limit of team ${team}`,
    installation: 'the budget of this installation',
  }[limit]
  if (state === 'near') return `More than 80% of ${whose} is used.`
  const raises = limit === 'installation' ? 'the operator' : 'an administrator'
  return `${whose[0]!.toUpperCase()}${whose.slice(1)} is used up. The agent cannot go on until ${raises} raises it.`
}
</script>

<template>
  <ul v-if="spend?.warnings.length" aria-label="Limits" class="space-y-2">
    <li v-for="warning in spend.warnings" :key="`${warning.limit}/${warning.team}`">
      <UAlert
        :color="warning.state === 'reached' ? 'error' : 'neutral'"
        variant="outline"
        icon="i-lucide-triangle-alert"
        :description="words(warning)"
      />
    </li>
  </ul>
</template>
