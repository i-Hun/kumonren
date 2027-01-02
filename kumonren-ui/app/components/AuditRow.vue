<script setup lang="ts">
import { t } from '~/utils/i18n'
const { entry, called, names } = defineProps<{
  entry: AuditEntry
  /** The names of the people whom the page knows, by id. */
  names: ReadonlyMap<string, string>
  /** The name of a person by their id. */
  called: (id: string) => string
}>()

const who = computed(() => actorName(entry.actor, called))
/** For whom it was done, when that is not who did it. */
const behalf = computed(() =>
  entry.on_behalf_of && entry.actor !== `person/${entry.on_behalf_of}`
    ? called(entry.on_behalf_of)
    : undefined,
)
const facts = computed(() =>
  Object.entries(entry.facts)
    .sort(([a], [b]) => a.localeCompare(b))
    .map(([name, value]) => `${name}=${withNames(String(value), names)}`)
    .join(' '),
)
</script>

<template>
  <li class="space-y-1 py-2 text-sm">
    <p class="flex flex-wrap items-baseline gap-x-3">
      <span class="font-semibold wrap-anywhere text-highlighted">{{ who }}</span>
      <span v-if="behalf" class="wrap-anywhere">{{ t('admin.behalf', { name: behalf }) }}</span>
      <code class="font-mono text-xs wrap-anywhere">{{ entry.action }}</code>
      <span>{{ entry.outcome }}</span>
      <time :datetime="entry.at" class="ml-auto text-muted">{{ dateTime(entry.at) }}</time>
    </p>
    <p class="flex flex-wrap gap-x-3 font-mono text-xs wrap-anywhere text-muted">
      <span>{{ withNames(entry.target, names) }}</span>
      <span v-if="facts">{{ facts }}</span>
    </p>
  </li>
</template>
