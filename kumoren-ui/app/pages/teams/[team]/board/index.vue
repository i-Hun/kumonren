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
  <ScrollPage v-else :title="`Board of ${team}`">
    <ErrorNote v-if="problem" :text="problem" />
    <template v-if="tasks">
      <p v-if="!tasks.length">No task yet.</p>
      <PageSection v-for="group in groups" :key="group.status" :title="group.status">
        <ul class="divide-y divide-default">
          <li
            v-for="task in group.tasks"
            :key="task.id"
            class="flex items-baseline justify-between gap-4 py-2.5 first:pt-0"
          >
            <ULink
              :to="`/teams/${team}/board/${encodeURIComponent(task.id)}`"
              class="min-w-0 wrap-anywhere"
            >
              {{ task.title }}
            </ULink>
            <span class="shrink-0 text-sm text-muted">{{
              assigneeName(task.assignee, session.person?.id)
            }}</span>
          </li>
        </ul>
      </PageSection>
      <TaskCreate :team="team" :tasks="tasks" @answered="load" />
    </template>
  </ScrollPage>
</template>
