<script setup lang="ts">
import type { components } from '~/types/api'

const props = defineProps<{ team: string; tasks: components['schemas']['BoardTask'][] }>()
const emit = defineEmits<{ answered: [] }>()

const api = useHub()
const session = useSessionStore()
const keys = retryKeys()
const title = ref('')
const body = ref('')
const assignee = ref('nobody')
const waitsFor = ref<string[]>([])
const plan = ref(emptyDraft())
const problem = ref('')
const busy = ref(false)

const assignees = [
  { value: 'nobody', label: 'Nobody' },
  { value: 'me', label: 'Me' },
  { value: agent, label: 'The agent' },
]
// A cancelled task is never done.
const open = computed(() =>
  props.tasks
    .filter((task) => task.status !== 'done' && task.status !== 'cancelled')
    .map((task) => ({ value: task.id, label: task.title })),
)

async function add() {
  if (busy.value || !title.value.trim()) return
  problem.value = ''
  // Classic is what the hub does without a plan, and only the agent has one.
  const goal = assignee.value === agent && plan.value.mode === 'goal'
  const read = goal ? planRequest(plan.value) : null
  if (read && 'field' in read) {
    problem.value = problemText({ status: 422, code: 'invalid', field: read.field })
    return
  }
  busy.value = true
  const chosen = assignee.value === 'me' ? (session.person?.id ?? null) : assignee.value
  const request = {
    title: title.value,
    body: body.value,
    assignee: chosen === 'nobody' ? null : chosen,
    waits_for: waitsFor.value,
    ...(read && { plan: read.plan }),
  }
  const done = await outcome(
    api.POST('/api/v1/teams/{team}/board', {
      params: { path: { team: props.team }, header: { 'idempotency-key': keys.of(request) } },
      body: request,
    }),
  )
  keys.answered(request, done.ok ? 200 : done.status)
  if (done.ok) {
    title.value = ''
    body.value = ''
    waitsFor.value = []
    plan.value = emptyDraft()
  } else problem.value = problemText(done)
  busy.value = false
  emit('answered')
}
</script>

<template>
  <PageSection title="New task">
    <form class="space-y-4" @submit.prevent="add">
      <UInput v-model="title" aria-label="Title" placeholder="Title" class="w-full" />
      <UTextarea v-model="body" aria-label="Body" placeholder="What to do" class="w-full" />
      <URadioGroup
        v-model="assignee"
        legend="Assignee"
        orientation="horizontal"
        :items="assignees"
        :ui="{ fieldset: 'flex-wrap' }"
      />
      <PlanFields v-if="assignee === agent" v-model="plan" />
      <UCheckboxGroup
        v-if="open.length"
        v-model="waitsFor"
        legend="Waits for"
        :items="open"
        :ui="{ label: 'wrap-anywhere' }"
      />
      <UButton type="submit" :loading="busy" :disabled="!title.trim()">Add task</UButton>
      <ErrorNote v-if="problem" :text="problem" />
    </form>
  </PageSection>
</template>
