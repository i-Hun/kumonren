<script setup lang="ts">
import type { Step, Turn } from '~/types/chat'
import { costText } from '~/utils/money'
import { isLive, stepsTitle } from '~/utils/turnState'

const { turn, model = null } = defineProps<{ turn: Turn; model?: string | null }>()
const names = computed(() => (turn.models.length > 0 ? turn.models.join(', ') : model))

const session = useSessionStore()

type Of<Kind extends Step['kind']> = Extract<Step, { kind: Kind }>

const modelNotes: Record<Of<'model_call'>['outcome'], string> = {
  answered: '',
  not_yet: 'No answer recorded yet',
  unknown: 'The outcome is unknown',
  not_sent: 'Not sent',
}
const toolNotes: Record<Of<'tool_call'>['outcome'], string> = {
  returned: '',
  started: 'Started; the result is not there yet',
  not_yet: 'The result is not there yet',
  held: 'Held for a person: it has not run',
  unknown: 'No result: the outcome is unknown',
  none: 'No result was recorded',
}
const approvalWords: Record<Of<'approval'>['event'], string> = {
  asked: 'Approval asked',
  approved: 'Approved',
  denied: 'Denied',
  used: 'Approval used',
  cancelled: 'Approval cancelled',
}

function by(step: Of<'approval'>): string {
  if (step.person === null || (step.event !== 'approved' && step.event !== 'denied')) return ''
  return step.person === session.person?.id ? ' by you' : ` by ${step.person}`
}

const icons = {
  model_call: 'i-lucide-sparkles',
  tool_call: 'i-lucide-wrench',
  document_read: 'i-lucide-file',
  approval: 'i-lucide-user-check',
}

/** The person has to answer now, and not to wait for the next look. */
const asking = computed(() => turn.state === 'waiting' && !turn.looks_again_at)
/** The request that has no answer yet: the last of the approvals, if it asks. */
const open = computed(() => {
  const last = turn.steps.findLastIndex((step) => step.kind === 'approval')
  const step = turn.steps[last]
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
  <details
    class="group rounded-lg border border-default"
    :open="isLive(turn) || turn.state === 'failed'"
  >
    <summary
      class="flex min-h-9 cursor-pointer list-none flex-wrap items-center gap-x-2 rounded-lg px-3 text-sm hover:bg-elevated"
    >
      <UIcon
        name="i-lucide-chevron-right"
        class="size-4 shrink-0 text-muted group-open:rotate-90 motion-safe:transition-transform"
      />
      <span class="font-medium text-highlighted">{{ stepsTitle(turn, costText(turn.cost)) }}</span>
      <span v-if="names" class="ml-auto wrap-anywhere text-muted">Model: {{ names }}</span>
    </summary>
    <ol v-if="turn.steps.length > 0" class="border-t border-default px-3 py-2 text-sm">
      <li
        v-for="(step, index) in turn.steps"
        :key="index"
        class="relative grid grid-cols-[1.25rem_minmax(0,1fr)] gap-x-2.5 gap-y-0.5 py-1"
      >
        <span
          v-if="index < turn.steps.length - 1"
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
            <span class="text-muted">Model call:</span>{{ ' '
            }}<span class="font-medium text-highlighted">{{ step.model }}</span>
          </span>
          <span
            v-if="modelNotes[step.outcome]"
            class="col-start-2"
            :class="step.outcome === 'unknown' ? 'text-error' : 'text-muted'"
          >
            {{ modelNotes[step.outcome] }}
          </span>
        </template>
        <template v-else-if="step.kind === 'tool_call'">
          <span class="wrap-anywhere">
            <span class="text-muted">Tool call:</span>{{ ' '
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
            {{ toolNotes[step.outcome] }}
          </span>
        </template>
        <span v-else-if="step.kind === 'document_read'" class="wrap-anywhere">
          <span class="text-muted">Document read:</span>{{ ' '
          }}<span class="font-medium text-highlighted">{{ step.name }}</span>
        </span>
        <span v-else class="wrap-anywhere">
          <span class="text-muted">{{ approvalWords[step.event] }}{{ by(step) }}:</span>{{ ' '
          }}<span class="font-medium text-highlighted">{{ step.tool }}</span>
        </span>
      </li>
    </ol>
  </details>
</template>
