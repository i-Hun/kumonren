<script setup lang="ts">
import { numberText, t } from '~/utils/i18n'
import type { Failure } from '~/utils/outcome'
import type { paths } from '~/types/api'

type Company =
  paths['/api/v1/sandbox-hosts']['get']['responses'][200]['content']['application/json']
type List =
  paths['/api/v1/teams/{team}/sandbox-hosts']['get']['responses'][200]['content']['application/json']

const labels = computed<Record<Company['runtime']['events'][number]['code'], string>>(() => ({
  network_denied: t('admin.networkDenied'),
  admitted: t('admin.admitted'),
  admission_denied: t('admin.admissionDenied'),
  withdrawn: t('admin.withdrawn'),
  withdrawal_denied: t('admin.withdrawalDenied'),
  finish_denied: t('admin.finishDenied'),
}))

/** Without `team`: the list of the company. */
const props = defineProps<{ team?: string; teams?: string[] }>()
const api = useHub()
const session = useSessionStore()
let generation = 0
const retry = shallowRef<{ keepDraft: boolean }>()
const list = shallowRef<List | Company | null>(null)
const runtime = computed(() => {
  const data = list.value
  return !props.team && data && 'runtime' in data ? data.runtime : null
})
const text = ref('')
const savedText = computed(() => list.value?.hosts?.join(', ') ?? '')
const dirty = computed(() => text.value !== savedText.value)
const problem = shallowRef<Failure | 'review'>()
const busy = ref(false)
const reviewing = ref<number>()
const scope = ref<string>()
const companyDraft = computed(() => scope.value === 'company' && dirty.value)
const target = shallowRef<List | null>(null)
const choices = computed(() => [
  { label: t('admin.companyList'), value: 'company' },
  ...(props.teams ?? []).map((name) => ({
    label: t('admin.teamName', { name }),
    value: `team/${name}`,
  })),
])

function review(id?: number) {
  reviewing.value = id
  scope.value = undefined
  target.value = null
  problem.value = undefined
}

async function select(value: string) {
  scope.value = value
  problem.value = undefined
  if (value === 'company') {
    target.value = list.value
    busy.value = false
    return
  }
  const started = generation
  target.value = null
  busy.value = true
  const team = value.slice('team/'.length)
  const read = await outcome(
    api.GET('/api/v1/teams/{team}/sandbox-hosts', { params: { path: { team } } }),
  )
  if (started !== generation) return
  if (read.ok) target.value = read.data
  else problem.value = read
  busy.value = false
}

async function allow(event: number, host: string) {
  const value = scope.value
  if (
    busy.value ||
    companyDraft.value ||
    !value ||
    !target.value?.may_change ||
    !target.value.hosts
  )
    return
  busy.value = true
  problem.value = undefined
  const started = generation
  const body = { event, host }
  const team = value.slice('team/'.length)
  const done = await outcome(
    value === 'company'
      ? api.POST('/api/v1/sandbox-hosts', { body })
      : api.POST('/api/v1/teams/{team}/sandbox-hosts', { params: { path: { team } }, body }),
  )
  if (started !== generation) return
  if (done.ok) return load(value !== 'company' && dirty.value)
  target.value = null
  scope.value = undefined
  problem.value = done.status === 409 ? 'review' : done
  busy.value = false
}

const now = computed(() => {
  const hosts = list.value?.hosts
  if (!hosts) return props.team ? t('admin.inheritHosts') : t('admin.operatorHosts')
  return t('admin.current', { hosts: hosts.length ? hosts.join(', ') : t('admin.nonePeriod') })
})

async function load(keepDraft = false) {
  const started = generation
  busy.value = true
  retry.value = undefined
  problem.value = undefined
  const read = props.team
    ? await outcome(
        api.GET('/api/v1/teams/{team}/sandbox-hosts', { params: { path: { team: props.team } } }),
      )
    : await outcome(api.GET('/api/v1/sandbox-hosts'))
  if (started !== generation) return
  if (read.ok) {
    list.value = read.data
    if (!keepDraft || !read.data.may_change) text.value = savedText.value
    if (scope.value && read.data.may_change) return select(scope.value)
  } else {
    review()
    list.value = null
    if (mayRepeat(read.status)) retry.value = { keepDraft }
    else text.value = ''
    problem.value = read
  }
  busy.value = false
}

/** `null` takes the list away. */
async function save(hosts: string[] | null) {
  if (busy.value || !list.value?.may_change) return
  const started = generation
  busy.value = true
  problem.value = undefined
  const at = { params: { path: { team: props.team ?? '' } } }
  const done = await outcome(
    hosts === null
      ? props.team
        ? api.DELETE('/api/v1/teams/{team}/sandbox-hosts', at)
        : api.DELETE('/api/v1/sandbox-hosts')
      : props.team
        ? api.PUT('/api/v1/teams/{team}/sandbox-hosts', { ...at, body: { hosts } })
        : api.PUT('/api/v1/sandbox-hosts', { body: { hosts } }),
  )
  if (started !== generation) return
  if (done.ok) {
    review()
    return load()
  }
  problem.value = done
  busy.value = false
}

const typed = () =>
  text.value
    .split(',')
    .map((host) => host.trim())
    .filter(Boolean)

onMounted(() => load())
// The page can stay mounted through sign-out. Ignore replies from the old session.
watch([() => session.person?.id, () => session.formKey], ([id]) => {
  generation++
  review()
  list.value = null
  text.value = ''
  retry.value = undefined
  busy.value = false
  if (id !== undefined) void load()
})
</script>

<template>
  <PageSection :title="team ? t('admin.hostsForTeam') : t('admin.hostsForCompany')">
    <ErrorNote
      v-if="problem"
      :text="problem === 'review' ? t('admin.reviewLists') : problemText(problem)"
    />
    <UButton v-if="retry" variant="outline" @click="load(retry.keepDraft)">
      {{ t('admin.retryRefresh') }}
    </UButton>
    <template v-if="list">
      <p class="wrap-anywhere">{{ now }}</p>
      <p class="text-sm text-muted">{{ t('admin.hostLimit') }}</p>
      <form v-if="list.may_change" class="flex flex-wrap gap-2" @submit.prevent="save(typed())">
        <UInput
          v-model="text"
          :disabled="busy"
          :aria-label="t('admin.enterHosts')"
          :placeholder="t('admin.hostsExample')"
          class="min-w-64 grow"
        />
        <UButton type="submit" :loading="busy">{{ t('admin.saveHosts') }}</UButton>
        <UButton color="neutral" variant="outline" :disabled="busy" @click="save(null)">
          {{ t('admin.resetHosts') }}
        </UButton>
        <p class="w-full text-sm text-muted">
          {{ t('admin.emptyHosts') }}
        </p>
      </form>
    </template>
  </PageSection>

  <PageSection v-if="runtime" :title="t('admin.activity')">
    <p class="flex flex-wrap gap-x-4 text-sm">
      <span>{{ runtime.launcher ? t('admin.configured') : t('admin.notConfigured') }}</span>
      <span>{{ t('admin.images', { n: numberText(runtime.images) }) }}</span>
      <span>{{ t('admin.sizes', { n: numberText(runtime.sizes) }) }}</span>
    </p>
    <p class="max-w-prose text-sm text-muted">
      {{ t('admin.activityHint') }}
    </p>
    <p v-if="!runtime.events.length">{{ t('admin.noActivity') }}</p>
    <ul v-else class="divide-y divide-default border-y border-default text-sm">
      <li v-for="event in runtime.events" :key="event.id" class="space-y-2 py-2">
        <p class="flex flex-wrap items-baseline gap-x-3">
          <span class="font-semibold text-highlighted">
            {{ labels[event.code] }}{{ event.operation ? `: ${event.operation}` : '' }}
          </span>
          <code
            v-if="event.code === 'network_denied' && event.host"
            class="font-mono text-xs wrap-anywhere"
          >
            {{ event.host }}
          </code>
          <time :datetime="event.at" class="ml-auto text-muted">{{ dateTime(event.at) }}</time>
        </p>
        <template v-if="list?.may_change && event.code === 'network_denied' && event.host">
          <UButton
            v-if="reviewing !== event.id"
            size="sm"
            variant="outline"
            :disabled="busy"
            @click="review(event.id)"
          >
            {{ t('admin.chooseList') }}
          </UButton>
          <div v-else class="space-y-2">
            <div class="flex flex-wrap gap-2">
              <USelect
                :model-value="scope"
                :items="choices"
                :placeholder="t('admin.chooseList')"
                :aria-label="t('admin.listToChange')"
                :disabled="busy"
                @update:model-value="select"
              />
              <UButton color="neutral" variant="ghost" :disabled="busy" @click="review()">{{
                t('admin.cancel')
              }}</UButton>
            </div>
            <template v-if="target?.may_change">
              <p v-if="!target.hosts">
                {{ scope === 'company' ? t('admin.noCompanyList') : t('admin.noTeamList') }}
              </p>
              <p v-else-if="target.hosts.includes(event.host)">{{ t('admin.alreadyListed') }}</p>
              <p v-else-if="companyDraft">
                {{ t('admin.unsavedHosts') }}
              </p>
              <template v-else>
                <p class="wrap-anywhere">
                  {{
                    t('admin.currentHosts', { hosts: target.hosts.join(', ') || t('admin.none') })
                  }}
                </p>
                <p class="wrap-anywhere">
                  {{ t('admin.addToList', { host: event.host, scope }) }}
                </p>
                <UButton :loading="busy" @click="allow(event.id, event.host)">{{
                  t('admin.addHost')
                }}</UButton>
              </template>
            </template>
          </div>
        </template>
      </li>
    </ul>
  </PageSection>
</template>
