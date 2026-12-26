<script setup lang="ts">
import type { paths } from '~/types/api'
import type { Outcome } from '~/utils/outcome'
import { pathOf } from '~/utils/conversationApi'
import { saveCsv } from '~/utils/csv'

type Report = paths['/api/v1/spend/report']['get']
type Row = Report['responses'][200]['content']['application/json']['rows'][number]
type By = NonNullable<NonNullable<Report['parameters']['query']>['by']>
type Limits = paths['/api/v1/limits']['get']['responses'][200]['content']['application/json']

const api = useHub()
const { spend, load: loadSpend } = useSpend()
const scope = ref('own')
const by = ref<By>('conversation')
const rows = ref<Row[]>()
const limits = ref<Limits>()
const words = ref('')
const problem = ref('')
const busy = ref(false)

const named: Record<By, string> = {
  conversation: 'Conversation',
  model: 'Model',
  day: 'Day',
  person: 'Person',
  team: 'Team',
}
const scopes = computed(() => [
  { label: 'Your spend', value: 'own' },
  ...(spend.value?.teams ?? []).map((team) => ({ label: `Team ${team}`, value: `team/${team}` })),
  ...(spend.value?.company ? [{ label: 'Everybody', value: 'company' }] : []),
])
function offered(of: string): By[] {
  if (of === 'own') return ['conversation', 'model', 'day']
  if (of === 'company') return ['person', 'team', 'model', 'day']
  return ['person', 'model', 'day']
}
const groups = computed(() =>
  offered(scope.value).map((value) => ({ label: `By ${named[value].toLowerCase()}`, value })),
)
/** A request counts for each team of its person, so rows by team add up to more. */
const total = computed(() => {
  if (by.value === 'team' || !rows.value?.length) return undefined
  const sum = (of: (row: Row) => number) => rows.value!.reduce((all, row) => all + of(row), 0)
  return costText({
    settled_micro: sum((row) => row.settled_micro),
    held_micro: sum((row) => row.held_micro),
  })
})
const columns = computed(() => [
  { accessorKey: 'label', header: named[by.value] },
  { accessorKey: 'requests', header: 'Model requests' },
  { accessorKey: 'cost', header: 'Cost' },
])
const many = computed(() => (limits.value?.limits.length ?? 0) > 10)
const found = computed(() => {
  const wanted = many.value ? words.value.trim().toLowerCase() : ''
  return (limits.value?.limits ?? []).filter((limit) => limit.name.toLowerCase().includes(wanted))
})

function addressOf(row: Row): string | undefined {
  if (by.value !== 'conversation' || !row.key) return undefined
  return pathOf({ team: row.team, name: row.key })
}

async function loadRows() {
  const asked = { scope: scope.value, by: by.value }
  const read = await outcome(api.GET('/api/v1/spend/report', { params: { query: asked } }))
  // A later choice has asked again.
  if (asked.scope !== scope.value || asked.by !== by.value) return
  rows.value = read.ok ? read.data.rows : undefined
  if (!read.ok) problem.value = problemText(read)
}

async function loadLimits() {
  const read = await outcome(api.GET('/api/v1/limits'))
  if (read.ok) limits.value = read.data
  else problem.value = problemText(read)
}

async function load() {
  problem.value = ''
  const mine = await loadSpend()
  if (!mine.ok) problem.value = problemText(mine)
  await Promise.all([loadRows(), loadLimits()])
}

/** One change at a time, and whether it was made. The limits are read again either way. */
async function change(send: () => Promise<Outcome<unknown>>): Promise<boolean> {
  busy.value = true
  problem.value = ''
  const done = await send()
  if (!done.ok) problem.value = problemText(done)
  await Promise.all([loadLimits(), loadSpend()])
  busy.value = false
  return done.ok
}

const inDollars = (micro: number) => micro / 1_000_000

function exportRows() {
  saveCsv(`spend-by-${by.value}.csv`, [
    [named[by.value], 'Id', 'Team', 'Model requests', 'Spent, USD', 'Held, USD'],
    ...(rows.value ?? []).map((row) => [
      row.label,
      row.key,
      row.team ?? '',
      row.requests,
      inDollars(row.settled_micro),
      inDollars(row.held_micro),
    ]),
  ])
}

function exportLimits() {
  saveCsv('limits.csv', [
    ['Kind', 'Id', 'Name', 'Used, USD', 'Limit, USD'],
    ...(limits.value?.limits ?? []).map((limit) => [
      limit.kind,
      limit.id,
      limit.name,
      inDollars(limit.used_micro),
      limit.limit_micro === null ? '' : inDollars(limit.limit_micro),
    ]),
  ])
}

watch(scope, (of) => {
  const next = offered(of)[0]!
  if (next === by.value) void loadRows()
  else by.value = next
})
watch(by, () => {
  rows.value = undefined
  void loadRows()
})
useWhenSignedIn(load)
</script>

<template>
  <ScrollPage title="Spend">
    <section class="space-y-3">
      <SpendWarnings />
      <ErrorNote v-if="problem" :text="problem" />
    </section>

    <PageSection title="What was spent">
      <p class="max-w-prose">
        Every model request at its price. Held money is a request whose price is not known yet. Days
        are in UTC.
      </p>
      <div class="flex flex-wrap gap-2">
        <USelect v-model="scope" :items="scopes" aria-label="Whose spend" class="min-w-48" />
        <USelect v-model="by" :items="groups" aria-label="Group by" class="min-w-40" />
        <UButton
          color="neutral"
          variant="outline"
          icon="i-lucide-download"
          class="ml-auto"
          :disabled="!rows?.length"
          @click="exportRows"
        >
          Export CSV
        </UButton>
      </div>
      <p v-if="rows && !rows.length">Nothing was spent.</p>
      <UTable
        v-else-if="rows"
        :data="rows.map((row) => ({ ...row, cost: costText(row) }))"
        :columns="columns"
        :ui="{ th: 'px-2 whitespace-normal', td: 'px-2 whitespace-normal' }"
      >
        <template #label-cell="{ row }">
          <ULink v-if="addressOf(row.original)" :to="addressOf(row.original)" class="wrap-anywhere">
            {{ row.original.label }}
          </ULink>
          <span v-else class="wrap-anywhere">{{ row.original.label }}</span>
        </template>
      </UTable>
      <p v-else role="status" class="text-muted">Loading…</p>
      <p v-if="total" class="font-semibold text-highlighted tabular-nums">Total {{ total }}</p>
    </PageSection>

    <PageSection title="Limits">
      <p class="max-w-prose">
        A limit covers everything spent since the installation began: it does not start over.
        {{ limits?.may_change ? '' : 'Only an administrator changes one.' }}
      </p>
      <div class="flex flex-wrap gap-2">
        <UInput
          v-if="many"
          v-model="words"
          type="search"
          aria-label="Find by name"
          placeholder="Find by name"
          class="grow"
        />
        <UButton
          color="neutral"
          variant="outline"
          icon="i-lucide-download"
          class="ml-auto"
          :disabled="!limits?.limits.length"
          @click="exportLimits"
        >
          Export limits
        </UButton>
      </div>
      <ul v-if="limits" class="divide-y divide-default border-y border-default">
        <LimitRow
          v-for="entry in found"
          :key="`${entry.kind}/${entry.id}`"
          :entry="entry"
          :changeable="limits.may_change"
          :busy="busy"
          :change="change"
        />
      </ul>
    </PageSection>
  </ScrollPage>
</template>
