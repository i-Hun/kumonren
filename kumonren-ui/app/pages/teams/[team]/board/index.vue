<script setup lang="ts">
import type { components } from '~/types/api'

const route = useRoute()
const team = String(route.params.team)

const api = useHub()
const session = useSessionStore()
const tasks = ref<components['schemas']['BoardTask'][]>()
const missing = ref(false)
const problem = ref('')
let asked = 0
const agents = useAgents()
const teams = computed(() => agents.value?.teams ?? [])

useHead({ title: `Board of ${team} · Kumonren` })

async function openBoard(other: string) {
  await navigateTo(`/teams/${encodeURIComponent(other)}/board`)
}

type BoardTask = components['schemas']['BoardTask']

function holds(task: BoardTask): string {
  if (task.asks === 'approval') return 'Waits for an approval'
  if (task.asks === 'question') return 'Has a question'
  if (task.block) return task.block.note
  if (task.status === 'review') return 'Somebody has to accept the result'
  if (task.status !== 'todo' || !task.waits_for.length) return ''
  const titles = task.waits_for.map(
    (id) => tasks.value?.find((other) => other.id === id)?.title ?? id,
  )
  return `Waits for: ${titles.join(', ')}`
}

/** The red hand: a person has to look. */
const needsPerson = (task: BoardTask) => !!task.block || !!task.waits_for_person

/** The head of a status, or one of its tasks. */
type Row = { status: BoardTask['status']; count: number; task?: BoardTask }

const rows = computed<Row[]>(() =>
  statuses.flatMap((status) => {
    const group = tasks.value?.filter((task) => task.status === status) ?? []
    if (!group.length) return []
    const count = group.length
    return [{ status, count }, ...group.map((task) => ({ status, count, task }))]
  }),
)

const columns = [
  { id: 'status', header: 'Status' },
  { id: 'task', header: 'Task' },
  { id: 'assignee', header: 'Assignee' },
  { id: 'holds', header: 'What holds it' },
]

// Each row is a grid of its own, so that a narrow screen can put it on two lines.
const grid =
  'grid grid-cols-[1.75rem_minmax(0,1fr)] items-center gap-x-3 px-4 md:grid-cols-[1.75rem_minmax(0,1fr)_10rem_minmax(0,1.1fr)] md:px-8'

async function load() {
  const mine = ++asked
  const read = await outcome(api.GET('/api/v1/teams/{team}/board', { params: { path: { team } } }))
  // A later question has a newer answer.
  if (mine !== asked) return
  missing.value = !read.ok && read.status === 404
  if (missing.value) tasks.value = undefined
  if (read.ok) tasks.value = read.data.tasks
  problem.value = read.ok || missing.value ? '' : problemText(read)
}

// Not while the session is over: every question would end it again.
useRefreshWhile(
  () => session.status === 'in' && !!tasks.value?.some((task) => task.status === 'running'),
  load,
)
useWhenSignedIn(load)
</script>

<template>
  <NotFound v-if="missing" />
  <PageFrame v-else :title="`Board of ${team}`">
    <template v-if="teams.length > 1" #action>
      <USelect
        :model-value="team"
        :items="teams"
        aria-label="Team"
        class="w-40"
        @update:model-value="openBoard"
      />
    </template>
    <div class="overflow-y-auto pb-6">
      <ErrorNote v-if="problem" class="mx-4 mt-4 md:mx-8" :text="problem" />
      <template v-if="tasks">
        <p v-if="!tasks.length" class="px-4 py-6 md:px-8">No task yet.</p>
        <UTable
          v-else
          :data="rows"
          :columns="columns"
          :get-row-id="(row: Row) => row.task?.id ?? row.status"
          :ui="{
            root: 'overflow-visible',
            base: 'block min-w-0',
            thead: 'block max-md:hidden',
            tbody: 'block',
            separator: 'hidden',
            tr: ['relative', grid],
            th: 'px-0 py-2 text-sm font-normal text-muted',
            td: 'min-w-0 p-0 py-2 text-sm whitespace-normal text-default max-md:py-1 max-md:nth-[n+3]:col-start-2',
          }"
          :meta="{
            class: {
              tr: (row) =>
                row.original.task
                  ? 'border-b border-default hover:bg-elevated'
                  : 'border-b border-default bg-elevated !flex',
            },
          }"
        >
          <template #status-header>
            <span class="sr-only">Status</span>
          </template>
          <template #status-cell="{ row }">
            <TaskMark :status="row.original.status" class="mx-1 block" />
            <span v-if="row.original.task" class="sr-only">{{ row.original.status }}</span>
          </template>
          <template #task-cell="{ row }">
            <NuxtLink
              v-if="row.original.task"
              :to="`/teams/${team}/board/${encodeURIComponent(row.original.task.id)}`"
              class="text-base wrap-anywhere after:absolute after:inset-0 focus-visible:after:outline-2 focus-visible:after:-outline-offset-2"
              :class="[
                row.original.status === 'blocked' || row.original.status === 'review'
                  ? 'font-semibold'
                  : 'font-medium',
                row.original.status === 'cancelled'
                  ? 'text-muted line-through'
                  : 'text-highlighted',
              ]"
              >{{ row.original.task.title }}</NuxtLink
            >
            <div v-else class="flex items-center gap-2 font-semibold">
              <h2 :class="row.original.status === 'blocked' ? 'text-error' : 'text-highlighted'">
                {{ row.original.status }}
              </h2>
              <UBadge
                :color="row.original.status === 'blocked' ? 'error' : 'neutral'"
                class="tabular-nums"
                aria-hidden="true"
                >{{ row.original.count }}</UBadge
              >
            </div>
          </template>
          <template #assignee-cell="{ row }">
            <span v-if="row.original.task" class="flex items-center gap-2">
              <FaceMark
                :name="markName(row.original.task.assignee, team, session.person)"
                size="xs"
              />
              <span class="truncate" :class="row.original.task.assignee === null && 'text-muted'">{{
                assigneeName(row.original.task.assignee, session.person?.id)
              }}</span>
            </span>
          </template>
          <template #holds-cell="{ row }">
            <span
              v-if="row.original.task"
              class="wrap-anywhere"
              :class="needsPerson(row.original.task) ? 'text-error' : 'text-muted'"
            >
              <UIcon
                v-if="needsPerson(row.original.task)"
                name="i-lucide-hand"
                class="mr-1.5 inline-block size-4 align-text-bottom"
              />{{ holds(row.original.task) }}
            </span>
          </template>
        </UTable>
        <div class="max-w-column px-4 py-6 md:px-8">
          <TaskCreate :team="team" :tasks="tasks" @answered="load" />
        </div>
      </template>
    </div>
  </PageFrame>
</template>
