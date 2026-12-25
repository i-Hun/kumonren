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
    <p v-if="problem" role="alert" class="text-error">{{ problem }}</p>
    <template v-if="tasks">
      <p v-if="!tasks.length">No task yet.</p>
      <section v-for="group in groups" :key="group.status" class="space-y-2">
        <h2 class="text-lg font-semibold text-highlighted">{{ group.status }}</h2>
        <ul class="space-y-1">
          <li v-for="task in group.tasks" :key="task.id">
            <ULink :to="`/teams/${team}/board/${encodeURIComponent(task.id)}`">
              {{ task.title }}
            </ULink>
            <span class="ml-2 text-sm text-muted">{{
              assigneeName(task.assignee, session.person?.id)
            }}</span>
          </li>
        </ul>
      </section>
      <TaskCreate :team="team" :tasks="tasks" @answered="load" />
    </template>
  </ScrollPage>
</template>
