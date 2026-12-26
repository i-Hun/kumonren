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

useHead({ title: () => `${task.value?.title ?? 'Task'} · Kumonren` })

// Not while the session is over: every question would end it again.
useRefreshWhile(() => session.status === 'in' && task.value?.status === 'running', load)
useWhenSignedIn(reload)
</script>

<template>
  <NotFound v-if="missing" />
  <PageFrame v-else :title="task?.title ?? 'Task'">
    <div class="overflow-y-auto px-4 py-5 md:px-8">
      <div class="grid max-w-talk grid-cols-1 gap-7">
        <ULink :to="`/teams/${team}/board`" class="justify-self-start">Board of {{ team }}</ULink>
        <ErrorNote v-if="problem" :text="problem" />
        <template v-if="task">
          <header class="space-y-2">
            <p class="flex flex-wrap items-center gap-x-4 gap-y-1 text-sm">
              <span
                class="flex items-center gap-2 font-medium"
                :class="task.status === 'blocked' ? 'text-error' : 'text-highlighted'"
              >
                <TaskMark :status="task.status" />{{ task.status }}
              </span>
              <span class="flex items-center gap-2 text-muted">
                Assignee:
                <FaceMark :name="markName(task.assignee, team, session.person)" size="xs" />
                <span class="font-semibold text-highlighted">{{
                  assigneeName(task.assignee, session.person?.id)
                }}</span>
              </span>
            </p>
            <p class="max-w-prose wrap-anywhere whitespace-pre-wrap">{{ task.body }}</p>
            <p v-if="run" class="text-sm wrap-anywhere text-muted">
              Latest run of the agent: {{ run.state }}, conversation {{ run.conversation }}, started
              by
              {{ assigneeName(run.started_by, session.person?.id) }}
            </p>
          </header>
          <AskingPanel
            v-if="task.block"
            icon="i-lucide-hand"
            :title="`Blocked, ${reasons[task.block.reason]}`"
          >
            <p class="wrap-anywhere whitespace-pre-wrap">{{ task.block.note }}</p>
          </AskingPanel>
          <AskingPanel
            v-if="task.status === 'running' && run?.state === 'waiting'"
            icon="i-lucide-hand"
            title="Waiting for an answer"
          >
            <p>
              The turn of the agent waits for an approval of an action. It is answered
              <ULink :to="pathOf({ team, name: run.conversation })"> in its conversation</ULink>.
              Approving an action is not accepting the result.
            </p>
          </AskingPanel>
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
          <PageSection v-if="attempts.length" title="Attempts">
            <div class="divide-y divide-default border-y border-default">
              <article v-for="attempt in attempts" :key="attempt.revision" class="space-y-1 py-2.5">
                <h3 class="font-semibold">
                  Revision {{ attempt.revision }} by
                  {{ assigneeName(attempt.who, session.person?.id) }}
                  <UBadge v-if="attempt.answer">
                    {{ answers[attempt.answer] }}
                  </UBadge>
                </h3>
                <p v-if="attempt.result !== null" class="wrap-anywhere whitespace-pre-wrap">
                  {{ attempt.result }}
                </p>
                <p
                  v-if="attempt.note !== null"
                  class="wrap-anywhere whitespace-pre-wrap text-muted"
                >
                  Note: {{ attempt.note }}
                </p>
              </article>
            </div>
          </PageSection>
        </template>
      </div>
    </div>
  </PageFrame>
</template>
