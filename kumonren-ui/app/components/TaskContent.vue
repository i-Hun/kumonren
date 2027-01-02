<script setup lang="ts">
import CardLimit from '~/components/CardLimit.vue'
import { modeName } from '~/utils/autonomy'
import { noticeText } from '~/utils/notice'
import { taskStatus } from '~/utils/board'
import { t } from '~/utils/i18n'
import { until } from '~/utils/turnState'
import type { BoardDetail } from '~/composables/useTeamBoard'

const {
  board,
  id,
  snapshot = undefined,
} = defineProps<{
  board: BoardAdapter
  id: string
  snapshot?: BoardCard[]
}>()
const emit = defineEmits<{ title: [title: string]; missing: []; answered: [] }>()
const detail = shallowRef<BoardDetail>()
const task = computed(() => detail.value?.task)

const attempts = computed(() => detail.value?.attempts ?? [])
const run = computed(() => detail.value?.run)
const evidenceRequired = computed(
  () => !board.personal && !!task.value && hasEvidenceRequirement(task.value.body),
)
const others = shallowRef<BoardCard[]>([])
const refreshing = ref(false)
const problem = shallowRef<() => string>()
const choosing = ref(false)
const held = computed(
  () => choosing.value || (!!task.value && !!startProblem(task.value, board.models.setting.value)),
)
let asked = 0

async function load(idle = false) {
  const mine = ++asked
  if (!idle) refreshing.value = true
  if (!snapshot) void board.people.load(idle)
  const read = await board.read(id, idle)
  // A later question has a newer answer.
  if (mine !== asked) return
  if (!read.ok && read.status === 404) {
    detail.value = undefined
    emit('missing')
    return
  }
  if (read.ok) {
    detail.value = read.data
    emit('title', read.data.task.title)
    const { task, run, attempts, comments, history } = read.data
    board.people.cover([
      task.assignee,
      run?.started_by,
      ...attempts.map((one) => one.who),
      ...comments.map((one) => one.author),
      ...(history ?? []).map((one) => one.who),
    ])
  }
  problem.value = read.ok ? undefined : () => problemText(read)
  // The panel already has the board's live list. Only a standalone picker needs a read.
  if (
    !snapshot &&
    read.ok &&
    (read.data.task.status === 'todo' || read.data.task.status === 'ready')
  ) {
    const list = await board.list(idle)
    if (mine !== asked) return
    if (list.ok) others.value = list.data.tasks
    else if (list.status === 404) emit('missing')
    else problem.value = () => problemText(list)
  }
  refreshing.value = false
}

function answered() {
  emit('answered')
  void load()
}

const runStates = computed(() => ({
  running: t('boards.runRunning'),
  waiting: t('boards.runWaiting'),
  stopping: t('boards.runStopping'),
  stopped: t('boards.runStopped'),
  done: t('boards.runDone'),
  failed: t('boards.runFailed'),
}))
const reasons = computed(() => ({
  needs_input: t('boards.needsInput'),
  no_access: t('boards.noAccess'),
  transient: t('boards.transient'),
}))

useBoardRefresh(
  () => !refreshing.value && !!task.value,
  () => load(true),
)
useWhenSignedIn(load)
useWhenSignedIn(board.models.load)
onBeforeUnmount(() => ++asked)
</script>

<template>
  <div class="grid max-w-talk grid-cols-1 gap-7">
    <ErrorNote v-if="problem" :text="problem()" />
    <template v-if="detail && task">
      <header class="space-y-2">
        <p class="flex flex-wrap items-center gap-x-4 gap-y-1 text-sm">
          <span
            class="flex items-center gap-2 font-medium"
            :class="task.status === 'blocked' ? 'text-error' : 'text-highlighted'"
          >
            <TaskMark :status="task.status" />{{ taskStatus(task.status) }}
          </span>
          <span class="flex items-center gap-2 text-muted">
            {{ t('boards.assignee') }}:
            <FaceMark :name="markName(task.assignee, board)" size="xs" />
            <span class="font-semibold text-highlighted">{{
              assigneeName(task.assignee, board.people, board.personal)
            }}</span>
          </span>
        </p>
        <div v-if="detail.rule" class="text-sm wrap-anywhere">
          <p class="font-medium text-highlighted">
            {{ t('autonomy.cardRule', { mode: modeName(detail.rule.mode) }) }}
          </p>
          <p v-if="detail.rule.quote" class="text-muted">
            {{ t('autonomy.cardQuote', { quote: detail.rule.quote }) }}
          </p>
        </div>
        <p v-if="!evidenceRequired" class="max-w-prose wrap-anywhere whitespace-pre-wrap">
          {{ detail.check?.criteria ?? task.body }}
        </p>
        <TaskPriority :board="board" :task="task" @answered="answered" />
        <CardLimit
          v-if="detail.autonomy && task.assignee === 'agent'"
          :board="board"
          :task="task"
          :limits="detail.autonomy"
          @answered="answered"
        />
        <TaskEdit
          :board="board"
          :task="task"
          :can-edit="detail.can_edit"
          :fixed-body="!!detail.check?.policy"
          @answered="answered"
        />
        <CardModelEditor
          :source="board.models"
          :task="task"
          :lease-expired="task.lease_expired"
          @answered="answered"
          @pending="choosing = $event"
        />
        <p v-if="run" class="text-sm wrap-anywhere text-muted">
          {{
            t('boards.latestRun', {
              state: runStates[run.state],
              conversation: run.conversation,
              by: assigneeName(run.started_by, board.people),
            })
          }}
        </p>
      </header>
      <AskingPanel v-if="task.block" icon="i-lucide-hand" :title="reasons[task.block.reason]">
        <p class="wrap-anywhere whitespace-pre-wrap">
          {{ noticeText(task.block.note, task.block.code) }}
        </p>
      </AskingPanel>
      <div v-if="detail.limit_looks_again_at" class="max-w-prose text-sm">
        <p class="font-medium text-highlighted">{{ t('boards.limitReached') }}</p>
        <p class="text-muted">
          {{ t('boards.limitWaits') }}
          <time :datetime="detail.limit_looks_again_at">{{
            until(detail.limit_looks_again_at)
          }}</time>.
        </p>
      </div>
      <AskingPanel
        v-if="task.asks === 'approval' && run?.state === 'waiting'"
        icon="i-lucide-hand"
        :title="t('boards.waitingAnswer')"
      >
        <p>
          {{ t('boards.approvalPrompt') }}
          <ULink :to="board.conversationPath(run.conversation)">
            {{ t('boards.inConversation') }}</ULink>.
          {{ t('boards.approvalExplanation') }}
        </p>
      </AskingPanel>
      <CardCheck v-if="detail.check" :check="detail.check" />
      <PageSection v-if="evidenceRequired" :title="t('boards.evidenceRequired')">
        <h3 class="font-semibold">{{ t('boards.criteria') }}</h3>
        <p
          v-if="task.body.length > evidenceMarker.length"
          class="max-w-prose wrap-anywhere whitespace-pre-wrap"
        >
          {{ task.body.slice(evidenceMarker.length).trim() }}
        </p>
        <p v-if="detail.plan.criterion" class="max-w-prose wrap-anywhere whitespace-pre-wrap">
          {{ detail.plan.criterion }}
        </p>
        <TaskAttempts
          v-if="attempts.length"
          :attempts="attempts"
          :people="board.people"
          :personal="board.personal"
          evidence-required
        />
      </PageSection>
      <TaskProposal v-if="detail.can_edit" :board="board" :task="task" @answered="answered" />
      <TaskActions
        :board="board"
        :evidence-required="evidenceRequired"
        :task="task"
        :others="snapshot ?? others"
        :run="run?.state ?? null"
        :held="held"
        @answered="answered"
      />
      <PageSection v-if="detail.delegation" :title="t('delegation.section')">
        <TaskDelegation :board="board" :delegation="detail.delegation" @answered="answered" />
      </PageSection>
      <TaskThread :board="board" :task="id" :comments="detail.comments" @answered="answered" />
      <TaskFiles :board="board" :task="id" :read="detail" />
      <CardThreadPost
        v-if="!board.personal && attempts.at(-1)?.result"
        :team="board.key.slice('team/'.length)"
        :task="id"
        :read="detail"
      />
      <TaskPlan :board="board" :task="task" :plan="detail.plan" :held="held" @answered="answered" />
      <TaskCycles
        v-if="!board.personal && (detail.plan.mode === 'goal' || detail.cycles.length)"
        :cycles="detail.cycles"
        :cost="detail.cost_micro"
      />
      <PageSection v-if="!evidenceRequired && attempts.length" :title="t('boards.attempts')">
        <TaskAttempts :attempts="attempts" :people="board.people" :personal="board.personal" />
      </PageSection>
      <TaskHistory
        v-if="detail.history?.length"
        :history="detail.history"
        :people="board.people"
        :personal="board.personal"
      />
    </template>
  </div>
</template>
