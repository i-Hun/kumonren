<script setup lang="ts">
import { dateTime } from '~/utils/dateTime'
import { t } from '~/utils/i18n'
import type { components } from '~/types/api'

// One run of a sandbox, in the words and numbers that the hub passes on.
const { run } = defineProps<{ run: components['schemas']['SandboxInstance'] }>()

type End = components['schemas']['SandboxEnd']

function ending(end: End) {
  return [
    end.reason,
    end.exit_code === null
      ? t('sandbox.exitUnknown')
      : t('sandbox.exitCode', { code: String(end.exit_code) }),
    end.signal === null ? null : t('sandbox.signal', { signal: String(end.signal) }),
    end.finished_at === null ? null : t('sandbox.at', { time: dateTime(end.finished_at) }),
  ]
    .filter((part) => part !== null)
    .join(' · ')
}

const container = computed(() => {
  const found = run.container
  if (found.state === 'waiting')
    return [t('sandbox.waiting'), found.reason].filter(Boolean).join(' · ')
  if (found.state === 'running')
    return found.started_at
      ? t('sandbox.since', { time: dateTime(found.started_at) })
      : t('sandbox.running')
  if (found.state === 'ended' && found.end) return `${t('sandbox.ended')} · ${ending(found.end)}`
  return t('sandbox.unreported')
})
</script>

<template>
  <dl class="grid grid-cols-[auto_minmax(0,1fr)] gap-x-4 gap-y-1">
    <dt class="text-muted">{{ t('sandbox.phase') }}</dt>
    <dd>{{ run.phase }}</dd>
    <template v-if="run.reason">
      <dt class="text-muted">{{ t('sandbox.reason') }}</dt>
      <dd>{{ run.reason }}</dd>
    </template>
    <dt class="text-muted">{{ t('sandbox.container') }}</dt>
    <dd class="wrap-anywhere">{{ container }}</dd>
    <dt class="text-muted">{{ t('sandbox.restarts') }}</dt>
    <dd>{{ run.restarts ?? t('sandbox.unreported') }}</dd>
    <template v-if="run.last_end">
      <dt class="text-muted">{{ t('sandbox.lastRestart') }}</dt>
      <dd class="wrap-anywhere">{{ ending(run.last_end) }}</dd>
    </template>
  </dl>
</template>
