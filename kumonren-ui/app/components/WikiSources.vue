<script setup lang="ts">
import { numberText, t } from '~/utils/i18n'
import type { paths } from '~/types/api'
import { teamPath } from '~/utils/teamSpace'

type Sources = paths['/api/v1/wiki/sources']
type Read = Sources['get']['responses'][200]['content']['application/json']
type Source = Read['sources'][number]
type Change = Sources['put']['requestBody']['content']['application/json']
const kinds = computed(() => ({
  tracker: t('wikiSources.tracker'),
  document: t('wikiSources.document'),
  repository: t('wikiSources.repository'),
}))
const issues = computed(() => ({
  broken_link: t('wikiSources.brokenLink'),
  missing_citation: t('wikiSources.missingCitation'),
  stale: t('wikiSources.stale'),
}))
const minMinutes = 5
const maxMinutes = 1440

const props = defineProps<{ team: string; scoped?: boolean }>()
const api = useHub()
const read = shallowRef<Read>()
const problem = shallowRef<() => string>()
const busy = ref(false)
const servers = shallowRef<string[]>([])
const server = ref<string>()
const kind = ref<Change['kind']>('tracker')
const minutes = ref(60)
const disconnecting = shallowRef<Source>()
const choices = computed<{ value: Change['kind']; label: string }[]>(() => [
  { value: 'tracker', label: kinds.value.tracker },
  { value: 'document', label: kinds.value.document },
  { value: 'repository', label: kinds.value.repository },
])
const existing = computed(() =>
  read.value?.sources.find((one) => one.server === server.value && one.kind === kind.value),
)
watch(existing, (one) => {
  if (one) minutes.value = one.minutes
})
const ready = computed(
  () =>
    !busy.value &&
    server.value &&
    Number.isInteger(minutes.value) &&
    minutes.value >= minMinutes &&
    minutes.value <= maxMinutes &&
    minutes.value !== existing.value?.minutes,
)

function edit(one: Source) {
  server.value = one.server
  kind.value = one.kind
  minutes.value = one.minutes
}

function safeLink(address: string) {
  const url = URL.parse(address)
  return url && url.protocol === 'https:' && !url.username && !url.password
}

// A team change unmounts this panel. Do not follow a late answer with another request.
let reading = 0
onBeforeUnmount(() => reading++)

// Read one set at a time: earlier pages may no longer be visible to this reader.
async function load(after?: number) {
  const now = ++reading
  busy.value = true
  read.value = undefined
  disconnecting.value = undefined
  servers.value = []
  problem.value = undefined
  const query = { team: props.team, after }
  const answer = await outcome(api.GET('/api/v1/wiki/sources', { params: { query } }))
  if (now !== reading) return
  read.value = answer.ok ? answer.data : undefined
  if (!answer.ok)
    problem.value = () => t('wikiSources.loadingFailed', { reason: problemText(answer) })
  if (read.value?.may_manage) {
    const accounts = await outcome(api.GET('/api/v1/connections'))
    if (now !== reading) return
    servers.value = accounts.ok
      ? accounts.data.connections
          .filter((one) => one.connected && one.description)
          .map((one) => one.server)
      : []
    if (!accounts.ok)
      problem.value = () => t('wikiSources.accountsFailed', { reason: problemText(accounts) })
    server.value = servers.value.length === 1 ? servers.value[0] : undefined
  }
  busy.value = false
}

async function change(body: Change) {
  if (busy.value || !read.value?.may_manage) return
  busy.value = true
  const now = reading
  const done = await outcome(api.PUT('/api/v1/wiki/sources', { body }))
  if (now !== reading) return
  await load()
  if (!done.ok) {
    const reloadProblem = problem.value
    problem.value = () =>
      reloadProblem ? `${problemText(done)} ${reloadProblem()}` : problemText(done)
  }
}

function save() {
  if (!ready.value || !server.value) return
  return change({
    team: props.team,
    server: server.value,
    kind: kind.value,
    minutes: minutes.value,
  })
}

useWhenSignedIn(() => load())
</script>

<template>
  <PageSection :title="t('wikiSources.title')">
    <ErrorNote v-if="problem" :text="problem()" />
    <p v-else-if="!read" role="status" class="text-muted">{{ t('library.loading') }}</p>
    <template v-if="read">
      <p v-if="!read.sources.length" class="text-sm text-muted">{{ t('wikiSources.empty') }}</p>
      <ul
        v-else
        :aria-label="t('wikiSources.connected')"
        class="divide-y divide-default border-y border-default"
      >
        <li v-for="one in read.sources" :key="`${one.server}/${one.kind}`" class="space-y-2 py-2">
          <div class="flex flex-wrap items-baseline gap-x-3 gap-y-1">
            <span class="font-semibold wrap-anywhere text-highlighted">
              {{ one.server }} · {{ kinds[one.kind] }}
            </span>
            <span class="text-sm text-muted">
              {{
                t(
                  'wikiSources.interval',
                  { n: numberText(one.minutes, { useGrouping: false }) },
                  one.minutes,
                )
              }}
            </span>
            <span class="text-sm text-muted">
              {{
                one.last_success
                  ? t('wikiSources.lastSuccess', { when: dateTime(one.last_success) })
                  : t('wikiSources.never')
              }}
            </span>
          </div>
          <ErrorNote v-if="one.error" quiet :text="t('wikiSources.updateFailed')" />
          <div v-if="read.may_manage" class="flex flex-wrap items-center gap-2">
            <template v-if="disconnecting === one">
              <p class="text-sm">{{ t('wikiSources.confirmDisconnect') }}</p>
              <UButton
                color="neutral"
                variant="outline"
                :disabled="busy"
                @click="disconnecting = undefined"
              >
                {{ t('library.cancel') }}
              </UButton>
              <UButton
                color="error"
                :disabled="busy"
                @click="change({ team, server: one.server, kind: one.kind, minutes: 0 })"
              >
                {{ t('wikiSources.disconnectSource') }}
              </UButton>
            </template>
            <template v-else>
              <UButton
                v-if="servers.includes(one.server)"
                color="neutral"
                variant="outline"
                :disabled="busy"
                @click="edit(one)"
              >
                {{ t('wikiSources.changeSchedule') }}
              </UButton>
              <UButton
                color="neutral"
                variant="outline"
                :disabled="busy"
                @click="disconnecting = one"
              >
                {{ t('admin.disconnect') }}
              </UButton>
            </template>
          </div>
        </li>
      </ul>
      <template v-if="read.may_manage">
        <p class="max-w-prose text-sm text-muted">
          {{ t('wikiSources.serverHint') }}
          <ULink to="/connections">{{ t('admin.accounts') }}</ULink>.
        </p>
        <form
          v-if="servers.length"
          :aria-label="t('wikiSources.schedule')"
          class="flex flex-wrap items-end gap-3"
          @submit.prevent="save"
        >
          <UFormField :label="t('wikiSources.server')" class="max-w-full">
            <USelect
              v-model="server"
              :items="servers"
              :placeholder="t('wikiSources.chooseServer')"
              :disabled="busy"
              class="max-w-full"
            />
          </UFormField>
          <URadioGroup
            v-model="kind"
            :legend="t('wikiSources.kind')"
            orientation="horizontal"
            :items="choices"
            :disabled="busy"
          />
          <UFormField
            :label="
              t('wikiSources.minutes', {
                min: numberText(minMinutes),
                max: numberText(maxMinutes, { useGrouping: false }),
              })
            "
          >
            <UInput
              v-model.number="minutes"
              type="number"
              :min="minMinutes"
              :max="maxMinutes"
              :disabled="busy"
            />
          </UFormField>
          <UButton type="submit" color="neutral" variant="outline" :disabled="!ready">
            {{ existing ? t('wikiSources.save') : t('wikiSources.connect') }}
          </UButton>
        </form>
      </template>
      <template v-if="read.pages.length">
        <h3 class="font-semibold text-highlighted">{{ t('wikiSources.readOnly') }}</h3>
        <ul :aria-label="t('wikiSources.pages')" class="divide-y divide-default">
          <li v-for="(page, index) in read.pages" :key="index" class="space-y-2 py-2 wrap-anywhere">
            <h4 class="font-semibold text-highlighted">{{ page.title }}</h4>
            <p class="text-sm text-muted">
              {{ page.server }} · {{ kinds[page.kind] }} ·
              {{ t('library.version', { version: page.version }) }}
              <ULink
                v-if="safeLink(page.url)"
                :to="page.url"
                external
                target="_blank"
                rel="noopener noreferrer"
                class="ml-2"
                >{{ t('wikiSources.original') }}</ULink
              >
            </p>
            <p class="max-w-prose whitespace-pre-wrap">{{ page.body }}</p>
          </li>
        </ul>
      </template>
    </template>
    <div v-if="read || problem" class="flex flex-wrap gap-2">
      <UButton
        v-if="read?.next"
        color="neutral"
        variant="outline"
        :disabled="busy"
        @click="load(read.next)"
      >
        {{ t('wikiSources.next') }}
      </UButton>
      <UButton color="neutral" variant="link" :disabled="busy" @click="load()">{{
        t('wikiSources.refresh')
      }}</UButton>
    </div>
  </PageSection>
  <PageSection v-if="read?.checks.length" :title="t('wikiSources.checks')">
    <ul :aria-label="t('wikiSources.checks')" class="divide-y divide-default">
      <li
        v-for="check in read.checks"
        :key="check.id"
        class="flex flex-wrap items-baseline gap-x-3 py-2"
      >
        <ULink
          :to="
            scoped
              ? teamPath(team, `wiki/${encodeURIComponent(check.id)}`)
              : `/wiki/${encodeURIComponent(check.id)}`
          "
          class="wrap-anywhere"
        >
          {{ check.title }}
        </ULink>
        <span class="text-sm">{{ check.issues.map((issue) => issues[issue]).join(' · ') }}</span>
      </li>
    </ul>
  </PageSection>
</template>
