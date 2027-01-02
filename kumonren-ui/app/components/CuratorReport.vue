<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { components } from '~/types/api'

const { report } = defineProps<{ report: components['schemas']['CuratorRun']['report'] }>()

const lists = computed(() =>
  [
    { title: t('curator.moved'), lines: report.moved },
    { title: t('curator.merged'), lines: report.merged.map((one) => `${one.old} → ${one.new}`) },
    { title: t('curator.unchecked'), lines: report.unchecked },
    { title: t('curator.stale'), lines: report.stale },
  ].filter((one) => one.lines.length),
)
</script>

<template>
  <div class="space-y-2 wrap-anywhere">
    <ErrorNote
      v-if="report.error"
      quiet
      :title="t('curator.error')"
      :text="reasonText(report.error)"
    />
    <div v-for="list in lists" :key="list.title">
      <h4 class="font-semibold text-highlighted">{{ list.title }}</h4>
      <ul class="list-disc pl-5">
        <li v-for="(line, index) in list.lines" :key="index">{{ line }}</li>
      </ul>
    </div>
    <div v-if="report.removed.length">
      <h4 class="font-semibold text-highlighted">{{ t('curator.removed') }}</h4>
      <ul class="list-disc space-y-1 pl-5">
        <li v-for="(one, index) in report.removed" :key="index">
          <p class="font-mono text-xs whitespace-pre-wrap">{{ one.line }}</p>
          <dl class="text-muted">
            <div v-if="one.reason" class="flex gap-2">
              <dt>{{ t('curator.removedReason') }}</dt>
              <dd class="min-w-0">{{ one.reason }}</dd>
            </div>
            <div v-if="one.evidence" class="flex gap-2">
              <dt>{{ t('curator.removedEvidence') }}</dt>
              <dd class="min-w-0">{{ one.evidence }}</dd>
            </div>
          </dl>
        </li>
      </ul>
    </div>
  </div>
</template>
