<script setup lang="ts">
import { t } from '~/utils/i18n'
import { dateTime } from '~/utils/dateTime'
import type { Failure } from '~/utils/outcome'
import type { components } from '~/types/api'

type Run = components['schemas']['CuratorRun']

const { scope, mayEdit } = defineProps<{ scope: string; mayEdit: boolean }>()
const emit = defineEmits<{ changed: [] }>()

const api = useHub()
const runs = shallowRef<Run[]>()
const problem = shallowRef<Failure>()
const failure = shallowRef<Failure>()
const queued = ref(false)
const busy = ref(false)

const kinds = computed(() => ({
  rebuild: t('curator.kindRebuild'),
  merge: t('curator.kindMerge'),
  archive: t('curator.kindArchive'),
}))
const running = computed(() => runs.value?.some((one) => one.state === 'running') ?? false)

async function load() {
  const read = await outcome(
    api.GET('/api/v1/skill-curator/runs', { params: { query: { scope } } }),
  )
  problem.value = read.ok ? undefined : read
  if (read.ok) runs.value = read.data.runs
}

async function runNow() {
  busy.value = true
  queued.value = false
  failure.value = undefined
  const done = await outcome(
    api.POST('/api/v1/skill-curator/runs', { params: { query: { scope } } }),
  )
  if (done.ok) queued.value = true
  else failure.value = done
  await load()
  busy.value = false
}

async function undo(run: Run) {
  busy.value = true
  queued.value = false
  failure.value = undefined
  const done = await outcome(
    api.POST('/api/v1/skill-curator/runs/{id}/undo', { params: { path: { id: run.id } } }),
  )
  if (!done.ok) failure.value = done
  await load()
  emit('changed')
  busy.value = false
}

function failureText(one: Failure) {
  return one.code === 'edited_since'
    ? t('curator.editedSince', { skill: one.skill ?? '' })
    : problemText(one)
}

useRefreshWhile(() => running.value, load)
// A run that ended may have archived skills.
watch(running, (now) => now || emit('changed'))
useWhenSignedIn(load)
</script>

<template>
  <PageSection :title="t('curator.runs')">
    <div class="flex flex-wrap items-center gap-3">
      <UButton :disabled="!mayEdit || busy" @click="runNow">{{ t('curator.runNow') }}</UButton>
      <UButton color="neutral" variant="outline" @click="load">{{ t('chat.readAgain') }}</UButton>
      <span v-if="queued" role="status" class="text-sm">{{ t('curator.queued') }}</span>
    </div>
    <ErrorNote v-if="failure" :text="failureText(failure)" />
    <ErrorNote v-if="problem" :text="problemText(problem)" />
    <p v-if="runs && !runs.length">{{ t('curator.noRuns') }}</p>
    <ul v-else-if="runs" class="divide-y divide-default border-y border-default text-sm">
      <li v-for="run in runs" :key="run.id" class="space-y-2 py-2.5">
        <div class="flex flex-wrap items-center gap-2">
          <h3 class="font-semibold text-highlighted">{{ kinds[run.kind] }}</h3>
          <UBadge :color="run.state === 'failed' ? 'error' : 'neutral'" variant="outline">
            {{ t(`curator.${run.state}`) }}
          </UBadge>
          <span class="mr-auto text-muted">{{ dateTime(run.started_at) }}</span>
          <UButton
            v-if="run.state === 'done'"
            size="xs"
            color="neutral"
            variant="outline"
            :disabled="!mayEdit || busy"
            @click="undo(run)"
            >{{ t('curator.undo') }}</UButton
          >
        </div>
        <p class="text-muted wrap-anywhere">
          {{ [...run.skills, run.model].filter(Boolean).join(' · ') }}
        </p>
        <CuratorReport :report="run.report" />
      </li>
    </ul>
  </PageSection>
</template>
