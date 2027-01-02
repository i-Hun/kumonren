<script setup lang="ts">
import { language, numberText, t } from '~/utils/i18n'
import type { Failure, Outcome } from '~/utils/outcome'

// A space in these values: no team and no id of a person can have them.
const company = ' * '
const anybody = ' ? '

type Listing = { entries: AuditEntry[]; next: number | null }

const api = useHub()
const session = useSessionStore()
const route = useRoute()

/** The teams whose log the person may read. All of them for an administrator and
 * an operator or an auditor. */
const teams = ref<string[]>()
const team = ref(company)
const person = ref(anybody)
const action = ref('')
const from = ref('')
const to = ref('')
/** What the list is of. The fields may already say something else. */
const shown = ref<AuditChoice>()
const entries = ref<AuditEntry[]>()
/** Where the older entries start. */
const older = ref<number | null>(null)
const problem = shallowRef<{ error: Failure; names?: boolean }>()
const busy = ref(false)
const names = ref(new Map<string, string>())
/** Whose names are read: each reading of them is written into the log. */
const read = new Set<string>()

const reads = computed(() => session.reviews || !!teams.value?.length)
const places = computed(() => [
  ...(session.reviews ? [{ label: t('admin.company'), value: company }] : []),
  ...(teams.value ?? []).map((one) => ({ label: t('admin.teamName', { name: one }), value: one })),
])
const labels = computed(() => personLabels(names.value))
/** Without the names, the entries say who by id. */
const called = (id: string) =>
  labels.value.get(id) ??
  (labels.value.size && /^[0-9a-f]{32}$/.test(id)
    ? `${t('library.formerUser')} (${id.slice(0, 8)})`
    : id)
const people = computed(() => [
  { label: t('admin.anybody'), value: anybody },
  ...[...labels.value]
    .map(([value, label]) => ({ label, value }))
    .sort((a, b) => a.label.localeCompare(b.label, language())),
])
const file = computed(
  () =>
    shown.value &&
    `/api/v1/audit?${new URLSearchParams({ ...auditQuery(shown.value), format: 'jsonl' })}`,
)

function chosen(): AuditChoice {
  return {
    team: team.value === company ? '' : team.value,
    person: person.value === anybody ? '' : person.value,
    action: action.value.trim(),
    from: from.value,
    to: to.value,
  }
}

/** A page of the log. The route also answers with a file, which only the link
 * asks for, so here it is always a list. */
function page(query: ReturnType<typeof auditQuery> & { before?: number }) {
  return outcome(api.GET('/api/v1/audit', { params: { query } })) as Promise<Outcome<Listing>>
}

/** An administrator, an operator or an auditor may read everybody, a lead the
 * people of their team. */
async function readNames(of: string) {
  const source = session.reviews ? company : of
  if (read.has(source)) return
  const answer = session.reviews
    ? await outcome(api.GET('/api/v1/people'))
    : await outcome(api.GET('/api/v1/teams/{team}/members', { params: { path: { team: of } } }))
  if (!answer.ok) {
    // The entries still say who by id.
    problem.value = { error: answer, names: true }
    return
  }
  read.add(source)
  const found =
    'people' in answer.data
      ? answer.data.people
      : [...answer.data.members, ...answer.data.candidates]
  names.value = new Map([...names.value, ...found.map(({ id, name }) => [id, name] as const)])
}

async function show() {
  if (busy.value) return
  busy.value = true
  problem.value = undefined
  const choice = chosen()
  const answer = await page(auditQuery(choice))
  if (answer.ok) {
    shown.value = choice
    entries.value = answer.data.entries
    older.value = answer.data.next
    await readNames(choice.team)
  } else {
    // A list of another choice would pass for this one.
    shown.value = entries.value = undefined
    older.value = null
    problem.value = { error: answer }
  }
  busy.value = false
}

async function showOlder() {
  if (busy.value || !shown.value || older.value === null) return
  busy.value = true
  problem.value = undefined
  const answer = await page({ ...auditQuery(shown.value), before: older.value })
  if (answer.ok) {
    entries.value = [...(entries.value ?? []), ...answer.data.entries]
    older.value = answer.data.next
  } else problem.value = { error: answer }
  busy.value = false
}

async function load() {
  problem.value = undefined
  const answer = await outcome(api.GET('/api/v1/teams'))
  if (!answer.ok) {
    problem.value = { error: answer }
    return
  }
  const first = teams.value === undefined
  teams.value = answer.data.teams
  if (!reads.value) return
  if (first) {
    // The page of a team leads here with its name.
    const wanted = String(route.query.team ?? '')
    const usual = session.reviews ? company : teams.value[0]!
    team.value = teams.value.includes(wanted) ? wanted : usual
  }
  await show()
}

useWhenSignedIn(load)
</script>

<template>
  <ScrollPage :title="t('admin.audit')">
    <section class="space-y-3">
      <p class="max-w-prose">
        {{ t('admin.auditHint') }}
      </p>
      <ErrorNote
        v-if="problem"
        :text="
          problem.names
            ? t('admin.namesFailed', { problem: problemText(problem.error) })
            : problemText(problem.error)
        "
      />
    </section>
    <template v-if="!teams">
      <UButton v-if="problem" color="neutral" variant="outline" @click="load">{{
        t('admin.tryAgain')
      }}</UButton>
      <p v-else role="status" class="text-center text-muted">{{ t('admin.loading') }}</p>
    </template>
    <p v-else-if="!reads">{{ t('admin.auditAccess') }}</p>
    <template v-else>
      <form class="grid max-w-xl gap-4 sm:grid-cols-2" @submit.prevent="show">
        <UFormField :label="t('admin.team')">
          <USelect v-model="team" :items="places" :aria-label="t('admin.team')" class="w-full" />
        </UFormField>
        <UFormField :label="t('admin.person')" :help="t('admin.personHint')">
          <USelect
            v-model="person"
            :items="people"
            :aria-label="t('admin.person')"
            class="w-full"
          />
        </UFormField>
        <UFormField :label="t('admin.action')" :help="t('admin.actionHint')" class="sm:col-span-2">
          <UInput v-model="action" class="w-full font-mono" />
        </UFormField>
        <UFormField :label="t('admin.from')">
          <UInput v-model="from" type="date" class="w-full" />
        </UFormField>
        <UFormField :label="t('admin.to')">
          <UInput v-model="to" type="date" class="w-full" />
        </UFormField>
        <div class="flex flex-wrap gap-2 sm:col-span-2">
          <UButton type="submit" :loading="busy">{{ t('admin.show') }}</UButton>
          <UButton
            v-if="file"
            :to="file"
            external
            download="audit.jsonl"
            color="neutral"
            variant="outline"
            icon="i-lucide-file-down"
          >
            {{ t('admin.download') }}
          </UButton>
        </div>
        <p class="text-sm text-muted sm:col-span-2">
          {{ t('admin.auditFile', { limit: numberText(10_000) }) }}
        </p>
      </form>
      <PageSection v-if="entries" :title="t('admin.entries')">
        <p v-if="!entries.length" role="status">{{ t('admin.noEntries') }}</p>
        <ul
          v-else
          :aria-label="t('admin.entries')"
          class="divide-y divide-default border-y border-default"
        >
          <AuditRow
            v-for="entry in entries"
            :key="entry.id"
            :entry="entry"
            :names="labels"
            :called="called"
          />
        </ul>
        <UButton
          v-if="older !== null"
          color="neutral"
          variant="outline"
          :loading="busy"
          @click="showOlder"
        >
          {{ t('admin.older') }}
        </UButton>
      </PageSection>
    </template>
  </ScrollPage>
</template>
