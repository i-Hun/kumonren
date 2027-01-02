<script setup lang="ts">
import type { Step, Turn } from '~/types/chat'
import { t } from '~/utils/i18n'
import { costText } from '~/utils/money'
import { isLive, stepsTitle } from '~/utils/turnState'

const {
  turn,
  steps = [],
  model = null,
} = defineProps<{ turn: Turn; steps?: Step[]; model?: string | null }>()
const names = computed(() => (turn.models.length > 0 ? turn.models.join(', ') : model))

const chat = useChatStore()
const session = useSessionStore()

const openAtFirst = computed(() => isLive(turn) || turn.state === 'failed')
// An open list needs its steps.
onMounted(() => openAtFirst.value && chat.showSteps(turn.turn_id))
function toggled(event: Event) {
  if ((event.target as HTMLDetailsElement).open) chat.showSteps(turn.turn_id)
}

/** The written agent that answered, from its `scope/name:number`. */
const written = computed(() => {
  const at = turn.agent?.lastIndexOf(':') ?? -1
  if (!turn.agent || at < 0) return undefined
  return t('chat.writtenVersion', {
    agent: turn.agent.slice(0, at),
    version: turn.agent.slice(at + 1),
  })
})

type Of<Kind extends Step['kind']> = Extract<Step, { kind: Kind }>

function modelNote(outcome: Exclude<Of<'model_call'>['outcome'], 'answered'>): string {
  switch (outcome) {
    case 'not_yet':
      return t('chat.noAnswerYet')
    case 'unknown':
      return t('chat.unknownOutcome')
    case 'not_sent':
      return t('chat.notSent')
    case 'refused':
      return t('chat.refusedForFree')
  }
}

function toolNote(outcome: Of<'tool_call'>['outcome']): string {
  switch (outcome) {
    case 'returned':
      return ''
    case 'started':
      return t('chat.started')
    case 'not_yet':
      return t('chat.pending')
    case 'held':
      return t('chat.held')
    case 'unknown':
      return t('chat.resultUnknown')
    case 'none':
      return t('chat.noResult')
  }
}

function approvalWords({ event, person }: Of<'approval'>): string {
  switch (event) {
    case 'asked':
      return t('chat.asked')
    case 'used':
      return t('chat.approvalUsed')
    case 'cancelled':
      return t('chat.approvalCancelled')
    case 'approved':
      if (person === null) return t('chat.approved')
      return person === session.person?.id
        ? t('chat.approvedByYou')
        : t('chat.approvedBy', { person })
    case 'denied':
      if (person === null) return t('chat.denied')
      return person === session.person?.id ? t('chat.deniedByYou') : t('chat.deniedBy', { person })
  }
}

const icons = {
  model_call: 'i-lucide-sparkles',
  tool_call: 'i-lucide-wrench',
  document_read: 'i-lucide-file',
  approval: 'i-lucide-user-check',
}

/** The person has to answer now, and not to wait for the next look. */
const asking = computed(
  () => turn.state === 'waiting' && !turn.looks_again_at && !turn.models_resume_at,
)
/** The request that has no answer yet: the last of the approvals, if it asks. */
const open = computed(() => {
  const last = steps.findLastIndex((step) => step.kind === 'approval')
  const step = steps[last]
  const asks = step?.kind === 'approval' && step.event === 'asked'
  return turn.state === 'waiting' && turn.approval && asks ? last : -1
})

/** The step that goes on turns, what waits for the person has the hand, an unknown outcome is red. */
function sign(step: Step, index: number): { icon: string; class: string } {
  if (step.kind === 'model_call' || step.kind === 'tool_call') {
    if (step.outcome === 'held' && asking.value)
      return { icon: 'i-lucide-hand', class: 'text-error' }
    if (step.outcome === 'unknown') return { icon: 'i-lucide-circle-alert', class: 'text-error' }
    if (turn.state === 'running' && (step.outcome === 'not_yet' || step.outcome === 'started')) {
      return { icon: 'i-lucide-loader-circle', class: 'text-lead motion-safe:animate-spin' }
    }
  }
  if (index === open.value && asking.value) {
    return { icon: 'i-lucide-hand', class: 'text-error' }
  }
  return { icon: icons[step.kind], class: 'text-muted' }
}
</script>

<template>
  <details class="group rounded-lg border border-default" :open="openAtFirst" @toggle="toggled">
    <summary
      class="flex min-h-9 cursor-pointer list-none flex-wrap items-center gap-x-2 rounded-lg px-3 text-sm hover:bg-elevated"
    >
      <UIcon
        name="i-lucide-chevron-right"
        class="size-4 shrink-0 text-muted group-open:rotate-90 motion-safe:transition-transform"
      />
      <span class="font-medium text-highlighted">{{
        stepsTitle(turn, steps, costText(turn.cost))
      }}</span>
      <span v-if="written" class="wrap-anywhere text-muted">{{ written }}</span>
      <span v-if="names" class="ml-auto wrap-anywhere text-muted">{{
        t('chat.modelName', { name: names })
      }}</span>
    </summary>
    <p
      v-if="steps.length === 0 && turn.step_count > 0"
      class="border-t border-default px-3 py-2 text-sm text-muted"
    >
      {{ t('chat.loading') }}
    </p>
    <ol v-if="steps.length > 0" class="border-t border-default px-3 py-2 text-sm">
      <li
        v-for="(step, index) in steps"
        :key="step.number"
        class="relative grid grid-cols-[1.25rem_minmax(0,1fr)] gap-x-2.5 gap-y-0.5 py-1"
      >
        <span
          v-if="index < steps.length - 1"
          class="absolute top-6 -bottom-1 left-2.5 w-px bg-accented"
          aria-hidden="true"
        />
        <UIcon
          :name="sign(step, index).icon"
          class="mt-0.5 size-4.5"
          :class="sign(step, index).class"
        />
        <template v-if="step.kind === 'model_call'">
          <span class="wrap-anywhere">
            <span class="text-muted">{{ t('chat.modelCall') }}</span>{{ ' '
            }}<span class="font-medium text-highlighted">{{ step.model }}</span
            ><span v-if="step.spare" class="text-muted">, {{ t('chat.spareModel') }}</span>
          </span>
          <span
            v-if="step.outcome !== 'answered'"
            class="col-start-2"
            :class="step.outcome === 'unknown' ? 'text-error' : 'text-muted'"
          >
            {{ modelNote(step.outcome) }}
          </span>
        </template>
        <template v-else-if="step.kind === 'tool_call'">
          <span class="wrap-anywhere">
            <span class="text-muted">{{ t('chat.toolCall') }}</span>{{ ' '
            }}<span class="font-medium text-highlighted">{{ step.name }}</span>
          </span>
          <code
            class="col-start-2 font-mono text-xs wrap-anywhere whitespace-pre-wrap text-muted"
            >{{ step.arguments }}</code
          >
          <pre
            v-if="step.result !== null"
            class="col-start-2 max-h-60 overflow-auto rounded-md bg-elevated px-2.5 py-1 font-mono text-xs wrap-anywhere whitespace-pre-wrap"
            >{{ step.result }}</pre>
          <span
            v-else
            class="col-start-2"
            :class="step.outcome === 'unknown' ? 'text-error' : 'text-muted'"
          >
            {{ toolNote(step.outcome) }}
          </span>
        </template>
        <span v-else-if="step.kind === 'document_read'" class="wrap-anywhere">
          <span class="text-muted">{{ t('chat.documentRead') }}</span>{{ ' '
          }}<span class="font-medium text-highlighted">{{ step.name }}</span>
        </span>
        <span v-else class="wrap-anywhere">
          <span class="text-muted">{{ approvalWords(step) }}:</span>{{ ' '
          }}<span class="font-medium text-highlighted">{{ step.tool }}</span>
        </span>
      </li>
    </ol>
  </details>
</template>
