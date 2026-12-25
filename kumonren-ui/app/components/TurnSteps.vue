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
</script>

<template>
  <details class="group" :open="isLive(turn)">
    <summary
      class="flex min-h-9 cursor-pointer list-none flex-wrap items-center gap-x-2 rounded-md text-sm text-muted"
    >
      <UIcon
        name="i-lucide-chevron-right"
        class="size-4.5 group-open:rotate-90 motion-safe:transition-transform"
      />
      <span>{{ stepsTitle(turn, costText(turn.cost)) }}</span>
      <span v-if="names" class="wrap-anywhere">Model: {{ names }}</span>
    </summary>
    <ol
      v-if="turn.steps.length > 0"
      class="divide-y divide-default rounded-xl border border-default text-sm"
    >
      <li
        v-for="(step, index) in turn.steps"
        :key="index"
        class="grid grid-cols-[1.125rem_minmax(0,1fr)] gap-x-2.5 gap-y-1 px-3.5 py-2"
      >
        <template v-if="step.kind === 'model_call'">
          <UIcon name="i-lucide-sparkles" class="mt-0.5 size-4.5 text-primary" />
          <span>Model call: {{ step.model }}</span>
          <span v-if="modelNotes[step.outcome]" class="col-start-2 text-muted">
            {{ modelNotes[step.outcome] }}
          </span>
        </template>
        <template v-else-if="step.kind === 'tool_call'">
          <UIcon name="i-lucide-wrench" class="mt-0.5 size-4.5 text-primary" />
          <span>Tool call: {{ step.name }}</span>
          <code class="col-start-2 text-[0.8125rem] wrap-anywhere whitespace-pre-wrap text-muted">{{
            step.arguments
          }}</code>
          <pre
            v-if="step.result !== null"
            class="col-start-2 max-h-60 overflow-auto rounded-lg bg-elevated px-3 py-2 text-[0.8125rem] wrap-anywhere whitespace-pre-wrap"
            >{{ step.result }}</pre>
          <span v-else class="col-start-2 text-muted">{{ toolNotes[step.outcome] }}</span>
        </template>
        <template v-else-if="step.kind === 'document_read'">
          <UIcon name="i-lucide-file" class="mt-0.5 size-4.5 text-primary" />
          <span>Document read: {{ step.name }}</span>
        </template>
        <template v-else>
          <UIcon name="i-lucide-user-check" class="mt-0.5 size-4.5 text-primary" />
          <span>{{ approvalWords[step.event] }}{{ by(step) }}: {{ step.tool }}</span>
        </template>
      </li>
    </ol>
  </details>
</template>
