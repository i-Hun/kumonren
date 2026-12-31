<script setup lang="ts">
import { t } from '~/utils/i18n'
import type { paths } from '~/types/api'
import { mayRepeat, type Outcome } from '~/utils/outcome'
import { destinationText, type ThreadDestination } from '~/utils/threadDestinations'

type Body = paths['/api/v1/triggers']['post']['requestBody']['content']['application/json']

const props = defineProps<{
  team?: string
  busy: boolean
  change: (send: () => Promise<Outcome<unknown>>) => Promise<boolean>
}>()
const emit = defineEmits<{ events: [{ name: string; address: string; secret: string }] }>()

const api = useHub()
const agents = props.team ? undefined : useAgents()
const conversations = useConversationsStore()

// A space in these values: no team or conversation can have them.
const personal = ' * '
const fresh = ' + '

const name = ref('')
const prompt = ref('')
const kind = ref<'once' | 'cron' | 'event'>('once')
const at = ref('')
const cron = ref('')
const zone = ref(Intl.DateTimeFormat().resolvedOptions().timeZone)
const check = ref<'standard' | 'signed' | 'token'>('standard')
const header = ref('')
const field = ref('')
const values = ref('')
const selectedTeam = ref(personal)
const conversation = ref(fresh)
const script = ref('')
const report = ref<'kept' | 'chat' | 'chat_if_news'>('kept')
const lost = ref(false)
/** A select has no empty value, so this stands for no thread. No thread has this id. */
const noThread = ' - '
const thread = ref(noThread)
const threads = shallowRef<ThreadDestination[]>([])
const posting = computed(() => thread.value !== noThread)

const kinds = computed<{ value: typeof kind.value; label: string }[]>(() => [
  { value: 'once', label: t('admin.once') },
  { value: 'cron', label: t('admin.repeat') },
  { value: 'event', label: t('admin.event') },
])
const checks = computed<{ value: typeof check.value; label: string }[]>(() => [
  { value: 'standard', label: t('admin.standard') },
  { value: 'signed', label: t('admin.signed') },
  { value: 'token', label: t('admin.token') },
])
const reports = computed<{ value: typeof report.value; label: string }[]>(() =>
  posting.value
    ? [
        { value: 'chat', label: t('admin.threadAll') },
        { value: 'chat_if_news', label: t('admin.threadNews') },
      ]
    : [
        { value: 'kept', label: t('admin.kept') },
        { value: 'chat', label: t('admin.reportChat') },
        { value: 'chat_if_news', label: t('admin.reportNews') },
      ],
)
const teams = computed(() => [
  { label: t('admin.personal'), value: personal },
  ...(agents?.value?.teams ?? []).map((one) => ({
    label: t('admin.teamName', { name: one }),
    value: one,
  })),
])
const chosenTeam = computed(
  () => props.team ?? (selectedTeam.value === personal ? null : selectedTeam.value),
)
const places = computed(() => [
  { label: t('admin.fresh'), value: fresh },
  ...(conversations.entries ?? [])
    .filter((entry) => entry.team === chosenTeam.value)
    .map((entry) => ({ label: entry.title, value: entry.name })),
])
watch(selectedTeam, () => (conversation.value = fresh))
watch(thread, () => {
  if (posting.value && report.value === 'kept') report.value = 'chat'
})

const threadChoices = computed(() => [
  { label: t('admin.threadNotPost'), value: noThread },
  ...threads.value.map((one) => ({ label: destinationText(one), value: one.id })),
])

async function loadThreads() {
  const team = chosenTeam.value
  thread.value = noThread
  threads.value = []
  if (!team) return
  const read = await outcome(
    api.GET('/api/v1/thread-destinations', { params: { query: { team } } }),
  )
  // A later choice of the team has a newer answer.
  if (read.ok && team === chosenTeam.value) threads.value = read.data.destinations
}
watch(chosenTeam, loadThreads)
useWhenSignedIn(loadThreads)

const needsHeader = computed(() => kind.value === 'event' && check.value !== 'standard')
/** The values that the person wrote, between commas. */
const wanted = computed(() =>
  values.value
    .split(',')
    .map((one) => one.trim())
    .filter((one) => one !== ''),
)
const only = computed(() =>
  field.value.trim() === '' && wanted.value.length === 0
    ? undefined
    : { field: field.value.trim(), values: wanted.value },
)
/** Both fields of the filter, or neither. */
const halfFilter = computed(
  () => only.value !== undefined && (only.value.field === '' || only.value.values.length === 0),
)
const when = computed(() => {
  if (kind.value === 'once') return at.value !== ''
  if (kind.value === 'cron') return cron.value.trim() !== '' && zone.value.trim() !== ''
  return !halfFilter.value && (!needsHeader.value || header.value.trim() !== '')
})
const valid = computed(() => name.value.trim() !== '' && prompt.value.trim() !== '' && when.value)

function body(): Body {
  return {
    name: name.value.trim(),
    prompt: prompt.value,
    team: chosenTeam.value,
    conversation: posting.value || conversation.value === fresh ? null : conversation.value,
    ...(posting.value && { destination: thread.value }),
    script: script.value.trim() === '' ? null : script.value,
    ...(report.value !== 'kept' && { report: report.value }),
    // The field holds the time of the clock here.
    ...(kind.value === 'once' && { at: new Date(at.value).toISOString() }),
    ...(kind.value === 'cron' && { cron: cron.value.trim(), zone: zone.value.trim() }),
    ...(kind.value === 'event' && {
      event: {
        check: check.value,
        ...(needsHeader.value && { header: header.value.trim() }),
        ...(only.value && { only: only.value }),
      },
    }),
  }
}

async function create() {
  if (!valid.value || props.busy) return
  lost.value = false
  const wanted = body()
  await props.change(async () => {
    const answer = await outcome(api.POST('/api/v1/triggers', { body: wanted }))
    if (answer.ok) {
      const { path, secret } = answer.data
      if (path && secret) {
        emit('events', { name: wanted.name, address: `${window.location.origin}${path}`, secret })
      }
      name.value = prompt.value = script.value = field.value = values.value = ''
    } else {
      // The hub takes no request key here: a second try may make a second one.
      lost.value = mayRepeat(answer.status)
    }
    return answer
  })
}
</script>

<template>
  <PageSection :title="t('admin.addSchedule')">
    <form class="grid max-w-xl gap-5" @submit.prevent="create">
      <UFormField :label="t('admin.name')" :help="t('admin.scheduleName')">
        <UInput v-model="name" class="w-full" :placeholder="t('admin.morning')" />
      </UFormField>
      <UFormField :label="t('admin.task')">
        <UTextarea v-model="prompt" class="w-full" :placeholder="t('admin.exampleTask')" />
      </UFormField>
      <URadioGroup v-model="kind" :legend="t('admin.starts')" :items="kinds" />
      <UFormField v-if="kind === 'once'" :label="t('admin.dateTime')">
        <UInput v-model="at" type="datetime-local" class="w-full" />
      </UFormField>
      <template v-else-if="kind === 'cron'">
        <UFormField :label="t('admin.cron')" :help="t('admin.cronHint')">
          <UInput v-model="cron" class="w-full font-mono" :placeholder="t('admin.cronExample')" />
        </UFormField>
        <UFormField :label="t('admin.timeZone')">
          <UInput v-model="zone" class="w-full" :placeholder="t('admin.zoneExample')" />
        </UFormField>
      </template>
      <template v-else>
        <UFormField :label="t('admin.programCheck')">
          <USelect
            v-model="check"
            :items="checks"
            :aria-label="t('admin.checkEvents')"
            class="w-full"
          />
        </UFormField>
        <UFormField v-if="needsHeader" :label="t('admin.header')">
          <UInput
            v-model="header"
            class="w-full font-mono"
            :placeholder="t('admin.signatureExample')"
          />
        </UFormField>
        <UFormField :label="t('admin.whenField')" :help="t('admin.fieldHint')">
          <UInput v-model="field" class="w-full font-mono" :placeholder="t('admin.fieldExample')" />
        </UFormField>
        <UFormField :label="t('admin.isOneOf')" :help="t('admin.valuesHint')">
          <UInput
            v-model="values"
            class="w-full font-mono"
            :placeholder="t('admin.valuesExample')"
          />
        </UFormField>
      </template>
      <UFormField v-if="!props.team && teams.length > 1" :label="t('admin.agent')">
        <USelect
          v-model="selectedTeam"
          :items="teams"
          :aria-label="t('admin.agent')"
          class="w-full"
        />
      </UFormField>
      <UFormField
        v-if="threads.length"
        :label="t('admin.threadPost')"
        :help="posting ? t('admin.threadPostHint') : undefined"
      >
        <USelect
          v-model="thread"
          :items="threadChoices"
          :aria-label="t('admin.threadPost')"
          class="w-full"
        />
      </UFormField>
      <UFormField v-if="!posting" :label="t('admin.conversation')">
        <USelect
          v-model="conversation"
          :items="places"
          :aria-label="t('admin.conversation')"
          class="w-full"
        />
      </UFormField>
      <UFormField :label="t('admin.result')" :help="posting ? undefined : t('admin.reportHint')">
        <USelect v-model="report" :items="reports" :aria-label="t('admin.result')" class="w-full" />
      </UFormField>
      <UFormField :label="t('admin.firstCommand')" :help="t('admin.firstHint')">
        <UTextarea v-model="script" class="w-full font-mono" :rows="2" />
      </UFormField>
      <p v-if="lost" role="status">
        {{ t('admin.lostSchedule') }}
      </p>
      <div>
        <UButton type="submit" :loading="busy" :disabled="!valid">{{ t('admin.create') }}</UButton>
      </div>
    </form>
  </PageSection>
</template>
