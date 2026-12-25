<script setup lang="ts">
import type { components } from '~/types/api'

const props = defineProps<{
  team: string
  task: components['schemas']['BoardTaskWithBody']
  plan: components['schemas']['Plan']
}>()
const emit = defineEmits<{ answered: [] }>()

const session = useSessionStore()
const { act, problem, busy } = useTaskAction(
  props.team,
  () => props.task.id,
  () => emit('answered'),
)
const draft = ref(emptyDraft())
const startAt = ref('')
const changing = ref(false)

const actions = computed(() => actionsFor(props.task, session.person?.id ?? '', null))
const can = (action: Action) => actions.value.includes(action)

// The form follows the plan of the card, until the person chooses.
watch(
  () => JSON.stringify(props.plan),
  () => (draft.value = draftOf(props.plan)),
  { immediate: true },
)

function refuseField(field: string) {
  problem.value = problemText({ status: 422, code: 'invalid', field })
}

async function save() {
  const read = planRequest(draft.value)
  if ('field' in read) return refuseField(read.field)
  if (await act({ action: 'plan', revision: props.task.revision, plan: read.plan }))
    changing.value = false
}

async function schedule() {
  const at = unixSeconds(startAt.value)
  if (at === null) return refuseField('start_at')
  if (await act({ action: 'schedule', revision: props.task.revision, start_at: at }))
    startAt.value = ''
}

/** The hub removes the schedule of a card that is stopped before its start. */
function unschedule() {
  return act({ action: 'stop', revision: props.task.revision })
}
</script>

<template>
  <section class="space-y-3">
    <h2 class="text-lg font-semibold text-highlighted">Plan</h2>
    <div class="space-y-1">
      <p>Mode: {{ plan.mode === 'goal' ? 'Goal' : 'Classic' }}</p>
      <template v-if="plan.mode === 'goal'">
        <p class="whitespace-pre-wrap">{{ plan.criterion }}</p>
        <ul class="text-sm text-muted">
          <li v-if="plan.check_command === null">A model judges the result</li>
          <li v-else>
            Check command:
            <code class="whitespace-pre-wrap">{{ plan.check_command }}</code>
          </li>
          <li>Cycle limit: {{ plan.max_cycles }}</li>
          <li v-if="plan.budget_micro !== null">Budget: {{ dollars(plan.budget_micro) }}</li>
          <li v-if="plan.deadline !== null">Deadline: {{ timeText(plan.deadline) }}</li>
        </ul>
      </template>
      <p v-if="plan.start_at !== null">Starts at {{ timeText(plan.start_at) }}</p>
      <p v-if="plan.start_note !== null" class="whitespace-pre-wrap text-warning">
        {{ plan.start_note }}
      </p>
    </div>
    <p v-if="problem" role="alert" class="text-error">{{ problem }}</p>
    <template v-if="can('plan')">
      <UButton v-if="!changing" color="neutral" variant="subtle" @click="changing = true">
        Change plan
      </UButton>
      <form v-else class="space-y-3" @submit.prevent="save">
        <PlanFields v-model="draft" />
        <p v-if="plan.start_at !== null" class="text-sm text-muted">
          A changed plan removes the schedule.
        </p>
        <UButton type="submit" :loading="busy">Save plan</UButton>
      </form>
    </template>
    <form v-if="can('schedule')" class="flex flex-wrap items-end gap-2" @submit.prevent="schedule">
      <UFormField label="Start at" help="Your local time">
        <UInput v-model="startAt" aria-label="Start at" type="datetime-local" />
      </UFormField>
      <UButton type="submit" :loading="busy" :disabled="!startAt">Schedule</UButton>
      <UButton
        v-if="plan.start_at !== null"
        color="neutral"
        variant="subtle"
        :loading="busy"
        @click="unschedule"
      >
        Unschedule
      </UButton>
    </form>
  </section>
</template>
