<script setup lang="ts">
import { t, language, numberText } from '~/utils/i18n'
import type { paths } from '~/types/api'
import type { Failure, Outcome } from '~/utils/outcome'
import { pathOf } from '~/utils/conversationApi'
import { saveCsv } from '~/utils/csv'
import { firstDay, type Span } from '~/utils/spendSpan'

type Report = paths['/api/v1/spend/report']['get']
type Row = Report['responses'][200]['content']['application/json']['rows'][number]
type By = NonNullable<NonNullable<Report['parameters']['query']>['by']>
type Limits = paths['/api/v1/limits']['get']['responses'][200]['content']['application/json']

const { team: scoped = undefined } = defineProps<{ team?: string }>()
const api = useHub()
const { spend, load: loadSpend } = useSpend()
const scope = ref(scoped ? `team/${scoped}` : 'own')
const by = ref<By>(scoped ? 'person' : 'conversation')
const span = ref<Span>('all')
const rows = ref<Row[]>()
const limits = ref<Limits>()
const words = ref('')
const problem = shallowRef<Failure>()
const busy = ref(false)

const named = (group: By) => t(`spend.${group}`)
const scopes = computed(() => [
  { label: t('spend.own'), value: 'own' },
  ...(spend.value?.teams ?? []).map((team) => ({
    label: t('spend.forTeam', { team }),
    value: `team/${team}`,
  })),
  ...(spend.value?.company ? [{ label: t('spend.company'), value: 'company' }] : []),
])
const team = computed(
  () => scoped ?? spend.value?.teams.find((name) => scope.value === `team/${name}`),
)
function offered(of: string): By[] {
  if (of === 'own') return ['conversation', 'model', 'day', 'month']
  if (of === 'company') return ['person', 'team', 'model', 'day', 'month']
  return ['person', 'model', 'day', 'month']
}
const spans = computed<{ label: string; value: Span }[]>(() => [
  { label: t('spend.all'), value: 'all' },
  { label: t('spend.today'), value: 'today' },
  { label: t('spend.week'), value: 'week' },
  { label: t('spend.days30'), value: 'days30' },
  { label: t('spend.thisMonth'), value: 'month' },
])
/** Spend over time has a bar in each row, as long as the row is dear. */
const overTime = computed(() => by.value === 'day' || by.value === 'month')
const dearest = computed(() =>
  Math.max(1, ...(rows.value ?? []).map((row) => row.settled_micro + row.held_micro)),
)
const costOf = (row: Row) => row.settled_micro + row.held_micro
const groups = computed(() =>
  offered(scope.value).map((value) => ({ label: t(`spend.by_${value}`), value })),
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
  { accessorKey: 'label', header: named(by.value) },
  { accessorKey: 'requests', header: t('spend.requests') },
  {
    accessorKey: 'tokens',
    header: t('spend.tokens'),
    // A phone has no room for it. The file has both numbers.
    meta: { class: { th: 'max-sm:hidden', td: 'max-sm:hidden' } },
  },
  { accessorKey: 'cost', header: t('spend.cost') },
])
const many = computed(() => (limits.value?.limits.length ?? 0) > 10)
const found = computed(() => {
  const wanted = many.value ? words.value.trim().toLowerCase() : ''
  return (limits.value?.limits ?? []).filter((limit) => limit.name.toLowerCase().includes(wanted))
})

function periodLabel(label: string) {
  if (!overTime.value || !/^\d{4}-\d{2}(-\d{2})?$/.test(label)) return label
  return new Date(label).toLocaleDateString(language(), {
    year: 'numeric',
    month: 'long',
    day: by.value === 'day' ? 'numeric' : undefined,
    timeZone: 'UTC',
  })
}

function addressOf(row: Row): string | undefined {
  if (by.value !== 'conversation' || !row.key) return undefined
  return pathOf({ team: row.team, name: row.key })
}

async function loadRows() {
  const chosen = span.value
  const since = firstDay(chosen, new Date())
  const asked = { scope: scope.value, by: by.value, ...(since ? { since } : {}) }
  const read = await outcome(api.GET('/api/v1/spend/report', { params: { query: asked } }))
  // A later choice has asked again.
  if (asked.scope !== scope.value || asked.by !== by.value || chosen !== span.value) return
  rows.value = read.ok ? read.data.rows : undefined
  if (!read.ok) problem.value = read
}

async function loadLimits() {
  const read = await outcome(api.GET('/api/v1/limits'))
  if (read.ok) limits.value = read.data
  else problem.value = read
}

async function load() {
  problem.value = undefined
  if (scoped) return loadRows()
  const mine = await loadSpend()
  if (!mine.ok) problem.value = mine
  await Promise.all([loadRows(), loadLimits()])
}

/** One change at a time, and whether it was made. The limits are read again either way. */
async function change(send: () => Promise<Outcome<unknown>>): Promise<boolean> {
  busy.value = true
  problem.value = undefined
  const done = await send()
  if (!done.ok) problem.value = done
  await Promise.all([loadLimits(), loadSpend()])
  busy.value = false
  return done.ok
}

const inDollars = (micro: number) => micro / 1_000_000

function exportRows() {
  saveCsv(`spend-by-${by.value}.csv`, [
    [
      named(by.value),
      t('spend.id'),
      t('spend.team'),
      t('spend.modelRequests'),
      t('spend.input'),
      t('spend.output'),
      t('spend.spentUsd'),
      t('spend.heldUsd'),
    ],
    ...(rows.value ?? []).map((row) => [
      row.label,
      row.key,
      row.team ?? '',
      row.requests,
      row.input_tokens,
      row.output_tokens,
      inDollars(row.settled_micro),
      inDollars(row.held_micro),
    ]),
  ])
}

function exportLimits() {
  saveCsv('limits.csv', [
    [
      t('spend.kind'),
      t('spend.id'),
      t('spend.name'),
      t('spend.reset'),
      t('spend.usedUsd'),
      t('spend.limitUsd'),
    ],
    ...(limits.value?.limits ?? []).flatMap((limit) =>
      (
        [
          [t('spend.never'), limit],
          [t('spend.daily'), limit.day],
          [t('spend.monthly'), limit.month],
        ] as const
      ).map(([every, of]) => [
        limit.kind,
        limit.id,
        limit.name,
        every,
        inDollars(of.used_micro),
        of.limit_micro === null ? '' : inDollars(of.limit_micro),
      ]),
    ),
  ])
}

watch(scope, (of) => {
  const next = offered(of)[0]!
  // The figures of the last choice would stand under the name of the new one.
  rows.value = undefined
  if (next === by.value) void loadRows()
  else by.value = next
})
watch([by, span], () => {
  rows.value = undefined
  void loadRows()
})
useWhenSignedIn(load)
</script>

<template>
  <ScrollPage :title="t('spend.spend')">
    <section v-if="!scoped || problem" class="space-y-3">
      <SpendWarnings v-if="!scoped" />
      <ErrorNote v-if="problem" :text="problemText(problem)" />
    </section>

    <PageSection :title="t('spend.spent')">
      <p class="max-w-prose">
        {{ t('spend.estimate') }}
      </p>
      <div class="flex flex-wrap gap-2">
        <USelect
          v-if="!scoped"
          v-model="scope"
          :items="scopes"
          :aria-label="t('spend.scope')"
          class="min-w-48"
        />
        <USelect v-model="by" :items="groups" :aria-label="t('spend.group')" class="min-w-40" />
        <USelect v-model="span" :items="spans" :aria-label="t('spend.when')" class="min-w-40" />
        <UButton
          color="neutral"
          variant="outline"
          icon="i-lucide-download"
          class="ml-auto"
          :disabled="!rows?.length"
          @click="exportRows"
        >
          {{ t('spend.csv') }}
        </UButton>
      </div>
      <p v-if="rows && !rows.length">{{ t('spend.none') }}</p>
      <UTable
        v-else-if="rows"
        :data="
          rows.map((row) => ({
            ...row,
            tokens: `${tokens(row.input_tokens)} / ${tokens(row.output_tokens)}`,
            cost: costText(row),
          }))
        "
        :columns="columns"
        :ui="{ th: 'px-2 whitespace-normal', td: 'px-2 whitespace-normal' }"
      >
        <template #requests-cell="{ row }">{{ numberText(row.original.requests) }}</template>
        <template #label-cell="{ row }">
          <ULink v-if="addressOf(row.original)" :to="addressOf(row.original)" class="wrap-anywhere">
            {{ row.original.label }}
          </ULink>
          <span v-else class="wrap-anywhere">{{ periodLabel(row.original.label) }}</span>
          <!-- The number stands beside it, so the bar is for the eye alone. -->
          <UProgress
            v-if="overTime"
            aria-hidden="true"
            data-testid="spend-bar"
            color="neutral"
            size="xs"
            :max="dearest"
            :model-value="costOf(row.original)"
            class="mt-1"
          />
        </template>
      </UTable>
      <p v-else role="status" class="text-muted">{{ t('spend.loading') }}</p>
      <p v-if="total" class="font-semibold text-highlighted tabular-nums">
        {{ t('spend.total', { total }) }}
      </p>
    </PageSection>

    <TeamOutcomes v-if="team" :team="team" />

    <PageSection v-if="!scoped" :title="t('spend.limits')">
      <p class="max-w-prose">
        {{ t('spend.limitsHint') }}
        {{ limits?.may_change ? '' : t('spend.adminOnly') }}
      </p>
      <div class="flex flex-wrap gap-2">
        <UInput
          v-if="many"
          v-model="words"
          type="search"
          :aria-label="t('spend.find')"
          :placeholder="t('spend.find')"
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
          {{ t('spend.exportLimits') }}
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
