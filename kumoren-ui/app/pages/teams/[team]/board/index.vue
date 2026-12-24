<script setup lang="ts">
import type { components } from '~/types/api'

const route = useRoute()
const team = String(route.params.team)

const api = useHubApi()
const { me } = useSession()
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
  const { data, error, response } = await api.GET('/api/v1/teams/{team}/board', {
    params: { path: { team } },
  })
  // A later question has a newer answer.
  if (mine !== asked) return
  missing.value = response.status === 404
  if (missing.value) tasks.value = undefined
  if (data) tasks.value = data.tasks
  problem.value = data || missing.value ? '' : problemText(error, response.status)
}

useRefreshWhile(() => !!tasks.value?.some((task) => task.status === 'running'), load)
onMounted(load)
</script>

<template>
  <SignedIn>
    <NotFound v-if="missing" />
    <div v-else class="space-y-8">
      <h1 class="text-2xl font-semibold text-highlighted">Board of {{ team }}</h1>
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
              <span class="ml-2 text-sm text-muted">{{ assigneeName(task.assignee, me?.id) }}</span>
            </li>
          </ul>
        </section>
        <TaskCreate :team="team" :tasks="tasks" @answered="load" />
      </template>
    </div>
  </SignedIn>
</template>
