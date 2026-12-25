<script setup lang="ts">
import type { components } from '~/types/api'
import { pathOf } from '~/utils/conversationApi'

type Schemas = components['schemas']

const route = useRoute()
const team = String(route.params.team)
const id = String(route.params.task)

const api = useHub()
const session = useSessionStore()
const task = ref<Schemas['BoardTaskWithBody']>()
const attempts = ref<Schemas['Attempt'][]>([])
const run = ref<{ conversation: string; state: string; started_by: string } | null>(null)
const others = ref<Schemas['BoardTask'][]>([])
const goal = ref<{
  plan: Schemas['Plan']
  cycles: Schemas['Cycle'][]
  cost: number
}>()
const missing = ref(false)
const problem = ref('')
let asked = 0

async function load() {
  const mine = ++asked
  const read = await outcome(
    api.GET('/api/v1/teams/{team}/board/{task}', { params: { path: { team, task: id } } }),
  )
  // A later question has a newer answer.
  if (mine !== asked) return
  missing.value = !read.ok && read.status === 404
  if (missing.value) {
    task.value = undefined
    attempts.value = []
    run.value = null
    others.value = []
    goal.value = undefined
  }
  if (read.ok) {
    task.value = read.data.task
    attempts.value = read.data.attempts
    run.value = read.data.run
    const { plan, cycles, cost_micro: cost } = read.data
    goal.value = { plan, cycles, cost }
  }
  problem.value = read.ok || missing.value ? '' : problemText(read)
}

/** The titles of the tasks that this one waits for, or could. */
async function loadOthers() {
  const read = await outcome(api.GET('/api/v1/teams/{team}/board', { params: { path: { team } } }))
  if (read.ok && !missing.value) others.value = read.data.tasks
}

async function reload() {
  await load()
  await loadOthers()
}

const answers = { accepted: 'accepted', sent_back: 'sent back', unblocked: 'unblocked' }
const reasons = { needs_input: 'needs input', no_access: 'no access', transient: 'a passing fault' }

// Not while the session is over: every question would end it again.
useRefreshWhile(() => session.status === 'in' && task.value?.status === 'running', load)
useWhenSignedIn(reload)
</script>

<template>
  <NotFound v-if="missing" />
  <ScrollPage v-else :title="task?.title ?? 'Task'">
    <ULink :to="`/teams/${team}/board`">Board of {{ team }}</ULink>
    <p v-if="problem" role="alert" class="text-error">{{ problem }}</p>
    <template v-if="task">
      <header class="space-y-2">
        <p class="flex items-center gap-2 text-sm text-muted">
          <UBadge color="neutral" variant="subtle">{{ task.status }}</UBadge>
          Assignee: {{ assigneeName(task.assignee, session.person?.id) }}
        </p>
        <p class="whitespace-pre-wrap">{{ task.body }}</p>
        <p v-if="task.block" class="whitespace-pre-wrap text-warning">
          Blocked, {{ reasons[task.block.reason] }}: {{ task.block.note }}
        </p>
        <p v-if="task.status === 'running' && run?.state === 'waiting'" class="text-warning">
          The turn of the agent waits for an approval of an action. It is answered
          <ULink :to="pathOf({ team, name: run.conversation })" class="underline">
            in its conversation</ULink
          >. Approving an action is not accepting the result.
        </p>
        <p v-if="run" class="text-sm text-muted">
          Latest run of the agent: {{ run.state }}, conversation {{ run.conversation }}, started by
          {{ assigneeName(run.started_by, session.person?.id) }}
        </p>
      </header>
      <TaskActions
        :team="team"
        :task="task"
        :others="others"
        :run="run?.state ?? null"
        @answered="reload"
      />
      <template v-if="goal">
        <TaskPlan
          v-if="task.assignee === agent || goal.plan.mode === 'goal'"
          :team="team"
          :task="task"
          :plan="goal.plan"
          @answered="reload"
        />
        <TaskCycles
          v-if="goal.plan.mode === 'goal' || goal.cycles.length"
          :cycles="goal.cycles"
          :cost="goal.cost"
        />
      </template>
      <section v-if="attempts.length" class="space-y-3">
        <h2 class="text-lg font-semibold text-highlighted">Attempts</h2>
        <article v-for="attempt in attempts" :key="attempt.revision" class="space-y-1">
          <h3 class="font-semibold">
            Revision {{ attempt.revision }} by {{ assigneeName(attempt.who, session.person?.id) }}
            <UBadge v-if="attempt.answer" color="neutral" variant="subtle">
              {{ answers[attempt.answer] }}
            </UBadge>
          </h3>
          <p v-if="attempt.result !== null" class="whitespace-pre-wrap">{{ attempt.result }}</p>
          <p v-if="attempt.note !== null" class="whitespace-pre-wrap text-muted">
            Note: {{ attempt.note }}
          </p>
        </article>
      </section>
    </template>
  </ScrollPage>
</template>
