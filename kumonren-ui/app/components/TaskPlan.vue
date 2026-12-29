<script setup lang="ts">
import { t, numberText } from '~/utils/i18n'
import type { components } from '~/types/api'

const props = defineProps<{
  board: BoardAdapter
  task: components['schemas']['BoardTaskWithBody']
  plan: components['schemas']['Plan']
  held: boolean
}>()
const emit = defineEmits<{ answered: [] }>()

const session = useSessionStore()
const { act, problem, busy } = useTaskAction(
  props.board,
  () => props.task.id,
  () => emit('answered'),
)
const draft = ref<PlanDraft>()
const startAt = ref('')
const confirming = shallowRef<{ task: BoardCard; at: number }>()

const actions = computed(() =>
  actionsFor(props.task, session.person?.id ?? '', null, props.board.personal),
)
const can = (action: Action) => actions.value.includes(action)

// A confirmation applies only to the assignment, attempt, model and plan shown.
watch(
  [
    () => props.task.assignment,
    () => props.task.revision,
    () => props.task.model,
    () => props.held,
    () => can('schedule'),
    () => JSON.stringify(props.plan),
  ],
  () => (confirming.value = undefined),
)

function refuseField(field: string) {
  problem.value = () => problemText({ status: 422, code: 'invalid', field })
}

async function save(input: PlanDraft) {
  const read = planRequest(input)
  if ('field' in read) return refuseField(read.field)
  if (await act({ action: 'plan', revision: props.task.revision, plan: read.plan }))
    draft.value = undefined
}

function askToSchedule() {
  if (props.held) return
  const at = unixSeconds(startAt.value)
  if (at === null) return refuseField('start_at')
  confirming.value = { task: props.task, at }
}

async function schedule() {
  if (!confirming.value) return
  const { task, at } = confirming.value
  confirming.value = undefined
  const { revision, model } = task
  if (model && (await act({ action: 'schedule', revision, start_at: at, model })))
    startAt.value = ''
}

/** The hub removes the schedule of a card that is stopped before its start. */
function unschedule() {
  return act({ action: 'stop', revision: props.task.revision })
}
</script>

<template>
  <PageSection
    v-if="task.assignee === agent || plan.mode === 'goal'"
    :title="board.personal ? t('boardTools.startTime') : t('boards.plan')"
  >
    <div class="space-y-1">
      <p v-if="!board.personal">
        {{ plan.mode === 'goal' ? t('boards.goalMode') : t('boards.classicMode') }}
      </p>
      <template v-if="plan.mode === 'goal'">
        <p class="wrap-anywhere whitespace-pre-wrap">{{ plan.criterion }}</p>
        <ul class="text-sm text-muted">
          <li v-if="plan.check_command === null">{{ t('boards.modelJudges') }}</li>
          <li v-else>
            {{ t('boards.checkCommand') }}
            <code class="wrap-anywhere whitespace-pre-wrap">{{ plan.check_command }}</code>
          </li>
          <li v-if="plan.max_cycles !== null">
            {{ t('boards.cycleLimit', { n: numberText(plan.max_cycles) }) }}
          </li>
          <li v-if="plan.budget_micro !== null">
            {{ t('boards.budget', { amount: dollars(plan.budget_micro) }) }}
          </li>
          <li v-if="plan.deadline !== null">
            {{ t('boards.deadline', { time: timeText(plan.deadline) }) }}
          </li>
        </ul>
      </template>
      <p v-if="plan.start_at !== null">
        {{ t('boards.starts', { time: timeText(plan.start_at) }) }}
      </p>
      <p v-if="plan.start_note !== null" class="font-semibold wrap-anywhere whitespace-pre-wrap">
        <UIcon name="i-lucide-info" class="mr-1.5 inline-block size-5 align-text-bottom" />{{
          plan.start_note
        }}
      </p>
    </div>
    <ErrorNote v-if="problem" :text="problem()" />
    <template v-if="can('plan')">
      <UButton v-if="!draft" color="neutral" variant="outline" @click="draft = draftOf(plan)">
        {{ t('boards.changePlan') }}
      </UButton>
      <form v-else class="space-y-3" @submit.prevent="save(draft)">
        <PlanFields v-model="draft" />
        <p v-if="plan.start_at !== null" class="text-sm text-muted">
          {{ t('boards.changeRemovesSchedule') }}
        </p>
        <UButton type="submit" :loading="busy">{{ t('boards.savePlan') }}</UButton>
      </form>
    </template>
    <AgentStart
      v-if="can('schedule') && confirming"
      :task="confirming.task"
      :at="confirming.at"
      @confirm="schedule"
      @cancel="confirming = undefined"
    />
    <form
      v-else-if="can('schedule')"
      class="flex flex-wrap items-end gap-2"
      @submit.prevent="askToSchedule"
    >
      <UFormField :label="t('boards.startAt')" :hint="t('boards.localTime')">
        <UInput v-model="startAt" :aria-label="t('boards.startAt')" type="datetime-local" />
      </UFormField>
      <UButton
        type="submit"
        color="neutral"
        variant="outline"
        :loading="busy"
        :disabled="!startAt || held"
        >{{ t('boards.schedule') }}</UButton
      >
      <UButton
        v-if="plan.start_at !== null"
        color="neutral"
        variant="outline"
        :loading="busy"
        @click="unschedule"
      >
        {{ t('boards.unschedule') }}
      </UButton>
    </form>
  </PageSection>
</template>
