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

const columns =
  'grid grid-cols-[1.75rem_minmax(0,1fr)] items-center gap-x-3 px-4 md:grid-cols-[1.75rem_minmax(0,1fr)_7.5rem_minmax(0,1.1fr)] md:px-8'

const groups = computed(() =>
  statuses
    .map((status) => ({ status, tasks: tasks.value?.filter((t) => t.status === status) ?? [] }))
    .filter((group) => group.tasks.length),
)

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
        <div
          v-else
          :class="columns"
          class="border-b border-default py-2 text-sm text-muted max-md:hidden"
          aria-hidden="true"
        >
          <span />
          <span>Task</span>
          <span>Assignee</span>
          <span>What holds it</span>
        </div>
        <section v-for="group in groups" :key="group.status">
          <div
            class="flex items-center gap-2 border-b border-default bg-elevated px-4 py-1.5 text-sm font-semibold md:px-8"
            :class="group.status === 'blocked' ? 'text-error' : 'text-highlighted'"
          >
            <TaskMark :status="group.status" class="mx-1" />
            <h2 class="ml-1.5">{{ group.status }}</h2>
            <span
              class="font-normal tabular-nums"
              :class="group.status !== 'blocked' && 'text-muted'"
              aria-hidden="true"
              >{{ group.tasks.length }}</span
            >
          </div>
          <ul>
            <li v-for="task in group.tasks" :key="task.id" class="border-b border-default">
              <NuxtLink
                :to="`/teams/${team}/board/${encodeURIComponent(task.id)}`"
                :class="columns"
                class="py-2 text-sm hover:bg-elevated focus-visible:-outline-offset-2"
              >
                <FaceMark
                  :name="markName(task.assignee, team, session.person)"
                  size="sm"
                  class="max-md:row-span-2 max-md:self-start"
                />
                <span
                  class="min-w-0 text-base wrap-anywhere"
                  :class="[
                    group.status === 'blocked' || group.status === 'review'
                      ? 'font-semibold'
                      : 'font-medium',
                    group.status === 'cancelled' ? 'text-muted line-through' : 'text-highlighted',
                  ]"
                  >{{ task.title }}</span
                >
                <span class="min-w-0 truncate text-muted max-md:col-start-2">{{
                  assigneeName(task.assignee, session.person?.id)
                }}</span>
                <span
                  class="min-w-0 wrap-anywhere max-md:col-start-2"
                  :class="needsPerson(task) ? 'text-error' : 'text-muted'"
                >
                  <UIcon
                    v-if="needsPerson(task)"
                    name="i-lucide-hand"
                    class="mr-1.5 inline-block size-4 align-text-bottom"
                  />{{ holds(task) }}
                </span>
              </NuxtLink>
            </li>
          </ul>
        </section>
        <div class="max-w-column px-4 py-6 md:px-8">
          <TaskCreate :team="team" :tasks="tasks" @answered="load" />
        </div>
      </template>
    </div>
  </PageFrame>
</template>
