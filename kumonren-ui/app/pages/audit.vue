<script setup lang="ts">
import type { Outcome } from '~/utils/outcome'

// A space in these values: no team and no id of a person can have them.
const company = 'the whole company'
const anybody = 'any person'

type Listing = { entries: AuditEntry[]; next: number | null }

const api = useHub()
const session = useSessionStore()
const route = useRoute()

/** The teams whose log the person may read. All of them for an administrator. */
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
const problem = ref('')
const busy = ref(false)
const names = ref(new Map<string, string>())
/** Whose names are read: each reading of them is written into the log. */
const read = new Set<string>()

const reads = computed(() => session.administrator || !!teams.value?.length)
const places = computed(() => [
  ...(session.administrator ? [{ label: 'The whole company', value: company }] : []),
  ...(teams.value ?? []).map((one) => ({ label: `Team ${one}`, value: one })),
])
const labels = computed(() => personLabels(names.value))
const called = (id: string) => labels.value.get(id) ?? id
const people = computed(() => [
  { label: 'Anybody', value: anybody },
  ...[...labels.value]
    .map(([value, label]) => ({ label, value }))
    .sort((a, b) => a.label.localeCompare(b.label)),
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

/** An administrator may read everybody, a lead the people of their team. */
async function readNames(of: string) {
  const source = session.administrator ? company : of
  if (read.has(source)) return
  const answer = session.administrator
    ? await outcome(api.GET('/api/v1/people'))
    : await outcome(api.GET('/api/v1/teams/{team}/members', { params: { path: { team: of } } }))
  if (!answer.ok) {
    // The entries still say who by id.
    problem.value = `The names could not be read. ${problemText(answer)}`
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
  problem.value = ''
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
    problem.value = problemText(answer)
  }
  busy.value = false
}

async function showOlder() {
  if (busy.value || !shown.value || older.value === null) return
  busy.value = true
  problem.value = ''
  const answer = await page({ ...auditQuery(shown.value), before: older.value })
  if (answer.ok) {
    entries.value = [...(entries.value ?? []), ...answer.data.entries]
    older.value = answer.data.next
  } else problem.value = problemText(answer)
  busy.value = false
}

async function load() {
  problem.value = ''
  const answer = await outcome(api.GET('/api/v1/teams'))
  if (!answer.ok) {
    problem.value = problemText(answer)
    return
  }
  const first = teams.value === undefined
  teams.value = answer.data.teams
  if (!reads.value) return
  if (first) {
    // The page of a team leads here with its name.
    const wanted = String(route.query.team ?? '')
    const usual = session.administrator ? company : teams.value[0]!
    team.value = teams.value.includes(wanted) ? wanted : usual
  }
  await show()
}

useWhenSignedIn(load)
</script>

<template>
  <ScrollPage title="Action log">
    <section class="space-y-3">
      <p class="max-w-prose">
        Who did what, the newest first. It holds no secret and no text of a message. Reading it is
        written into it too.
      </p>
      <ErrorNote v-if="problem" :text="problem" />
    </section>
    <template v-if="!teams">
      <UButton v-if="problem" color="neutral" variant="outline" @click="load">Try again</UButton>
      <p v-else role="status" class="text-center text-muted">Loading…</p>
    </template>
    <p v-else-if="!reads">Only an administrator and a lead of a team read the action log.</p>
    <template v-else>
      <form class="grid max-w-xl gap-4 sm:grid-cols-2" @submit.prevent="show">
        <UFormField label="Team">
          <USelect v-model="team" :items="places" aria-label="Team" class="w-full" />
        </UFormField>
        <UFormField label="Person" help="Who did it, or for whom.">
          <USelect v-model="person" :items="people" aria-label="Person" class="w-full" />
        </UFormField>
        <UFormField label="Action" help="Such as role.changed." class="sm:col-span-2">
          <UInput v-model="action" class="w-full font-mono" />
        </UFormField>
        <UFormField label="From">
          <UInput v-model="from" type="date" class="w-full" />
        </UFormField>
        <UFormField label="To">
          <UInput v-model="to" type="date" class="w-full" />
        </UFormField>
        <div class="flex flex-wrap gap-2 sm:col-span-2">
          <UButton type="submit" :loading="busy">Show</UButton>
          <UButton
            v-if="file"
            :to="file"
            external
            download="audit.jsonl"
            color="neutral"
            variant="outline"
            icon="i-lucide-file-down"
          >
            Download
          </UButton>
        </div>
        <p class="text-sm text-muted sm:col-span-2">
          The file has one entry in a line as JSON, at most the newest 10,000.
        </p>
      </form>
      <PageSection v-if="entries" title="Entries">
        <p v-if="!entries.length" role="status">No entry matches.</p>
        <ul v-else aria-label="Entries" class="divide-y divide-default border-y border-default">
          <AuditRow v-for="entry in entries" :key="entry.id" :entry="entry" :called="called" />
        </ul>
        <UButton
          v-if="older !== null"
          color="neutral"
          variant="outline"
          :loading="busy"
          @click="showOlder"
        >
          Show older
        </UButton>
      </PageSection>
    </template>
  </ScrollPage>
</template>
