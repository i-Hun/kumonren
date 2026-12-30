<script setup lang="ts">
import { t } from '~/utils/i18n'
import { pathOf, teamConversationPath } from '~/utils/conversationApi'
import type { Failure, Outcome } from '~/utils/outcome'
import type { Trigger, TriggerRun } from '~/utils/triggers'

const props = defineProps<{
  entry: Trigger
  team?: string
  busy: boolean
  change: (send: () => Promise<Outcome<unknown>>) => Promise<boolean>
}>()

function conversation(name: string) {
  return props.team
    ? teamConversationPath(props.team, name)
    : pathOf({ team: props.entry.team, name })
}

const api = useHub()
const path = computed(() => ({ path: { id: props.entry.id } }))
const removing = ref(false)
const shown = ref(false)
const runs = ref<TriggerRun[]>()
const problem = shallowRef<Failure>()

const address = computed(() =>
  props.entry.event ? `${window.location.origin}${props.entry.event.path}` : '',
)
const checked = computed(() => {
  const event = props.entry.event
  if (!event) return ''
  if (event.check === 'standard') return t('admin.checkedStandard')
  if (event.check === 'signed') return t('admin.checkedSigned', { header: event.header })
  return t('admin.checkedToken', { header: event.header })
})
const filtered = computed(() => {
  const only = props.entry.event?.only
  return only
    ? t('admin.onlyWhen', { field: only.field, values: only.values.join(` ${t('admin.or')} `) })
    : ''
})
/** A single time that has started has nothing to pause. */
const goesOn = computed(() => props.entry.next_at !== null || !!props.entry.event)

async function load() {
  const read = await outcome(api.GET('/api/v1/triggers/{id}/runs', { params: path.value }))
  if (read.ok) {
    runs.value = read.data.runs
    problem.value = undefined
  } else problem.value = read
}

function toggle() {
  shown.value = !shown.value
  if (shown.value) void load()
}

// A run that waits is sent within seconds. One that keeps waiting is asked less often.
useRefreshWhile(
  () => shown.value && !!runs.value?.some((run) => run.state === 'due'),
  load,
  () => 2000,
)

function pause(paused: boolean) {
  const definition_version = props.entry.definition_version
  const body =
    !paused && definition_version !== undefined ? { paused, definition_version } : { paused }
  return props.change(async () => {
    const done = await outcome(
      api.PUT('/api/v1/triggers/{id}/paused', { params: path.value, body }),
    )
    // Pausing drops what waits to be sent.
    if (shown.value) await load()
    return done
  })
}

function remove() {
  return props.change(() => outcome(api.DELETE('/api/v1/triggers/{id}', { params: path.value })))
}
</script>

<template>
  <li class="space-y-3 py-2.5 text-sm">
    <div class="flex flex-wrap items-center gap-2">
      <div class="mb-1 min-w-0 basis-full space-y-1">
        <p class="flex flex-wrap items-center gap-2">
          <span class="font-semibold wrap-anywhere text-highlighted">{{ entry.name }}</span>
          <UBadge v-if="entry.paused">{{ t('admin.paused') }}</UBadge>
        </p>
        <p class="text-muted">
          {{ startsText(entry) }}
          {{ entry.team ? t('admin.asksTeam', { team: entry.team }) : t('admin.asksOwn') }}
          {{ entry.conversation ? t('admin.sameConversation') : t('admin.newConversation') }}
          {{ reportText(entry) }}
        </p>
        <p class="line-clamp-3 max-w-prose whitespace-pre-wrap">{{ entry.prompt }}</p>
        <p v-if="entry.script" class="text-muted">
          {{ t('admin.firstRuns') }}
          <code class="font-mono text-xs wrap-anywhere">{{ entry.script }}</code>
        </p>
        <p v-if="address" class="text-muted">
          <code class="font-mono text-xs wrap-anywhere">{{ address }}</code>
          {{ checked }}
          {{ filtered }}
        </p>
        <p v-if="entry.conversation">
          <ULink :to="conversation(entry.conversation)">
            {{ t('admin.openConversation') }}
          </ULink>
        </p>
      </div>
      <UButton
        :aria-label="t('admin.startsOf', { name: entry.name })"
        :aria-expanded="shown"
        color="neutral"
        variant="outline"
        @click="toggle"
      >
        {{ t('admin.pastStarts') }}
      </UButton>
      <UButton
        v-if="goesOn"
        :aria-label="
          entry.paused
            ? t('admin.resumeNamed', { name: entry.name })
            : t('admin.pauseNamed', { name: entry.name })
        "
        color="neutral"
        variant="outline"
        :disabled="busy"
        @click="pause(!entry.paused)"
      >
        {{ entry.paused ? t('admin.resume') : t('admin.pause') }}
      </UButton>
      <UButton
        :aria-label="t('admin.removeNamed', { name: entry.name })"
        color="error"
        variant="outline"
        :disabled="busy"
        @click="removing = true"
      >
        {{ t('admin.remove') }}
      </UButton>
    </div>
    <div v-if="removing" class="flex flex-wrap items-center gap-2">
      <p class="grow">{{ t('admin.removeSchedule') }}</p>
      <UButton color="error" :disabled="busy" @click="remove">{{
        t('admin.removeForever')
      }}</UButton>
      <UButton color="neutral" variant="ghost" @click="removing = false">{{
        t('admin.cancel')
      }}</UButton>
    </div>
    <div v-if="shown" class="space-y-2">
      <ErrorNote v-if="problem" :text="problemText(problem)" />
      <p v-if="!runs && !problem" class="text-muted">{{ t('admin.loading') }}</p>
      <p v-else-if="runs && !runs.length" class="text-muted">
        {{ t('admin.noRuns') }}
      </p>
      <ul
        v-else-if="runs"
        :aria-label="t('admin.pastStartsOf', { name: entry.name })"
        class="space-y-1"
      >
        <li v-for="(run, index) in runs" :key="index" class="flex flex-wrap gap-x-2">
          <span class="tabular-nums">{{ dateTime(run.planned_at) }}</span>
          <ULink v-if="run.conversation" :to="conversation(run.conversation)">
            {{ t('admin.sent') }}
          </ULink>
          <span v-else-if="run.state === 'refused'">
            {{ t('admin.notSent', { reason: noteText(run.note ?? '') }) }}
          </span>
          <span v-else>{{ t('admin.queued') }}</span>
          <span v-if="run.delivery" class="text-muted">{{ deliveryText(run) }}</span>
        </li>
      </ul>
    </div>
  </li>
</template>
