<script setup lang="ts">
import type { Turn } from '~/types/chat'
import { notesOf } from '~/utils/disclosures'
import { t } from '~/utils/i18n'
import { failedTurnText } from '~/utils/outcome'
import { clock, stallStep, until } from '~/utils/turnState'

const {
  turn,
  model = null,
  team = null,
} = defineProps<{
  turn: Turn
  model?: string | null
  /** The reply while it is being written. */
  liveText: string
  /** It had already failed when the conversation was first read. */
  past?: boolean
  /** The team of the conversation, null in the person's own. */
  team?: string | null
}>()

const notes = computed(() => notesOf(turn))

const stallAdvice = computed(() => {
  if (turn.state !== 'running' || !turn.stall) return undefined
  const { controls } = turn.stall
  if (controls.includes('wait')) {
    return controls.includes('stop') ? t('chat.stallWaitOrStop') : t('chat.stallWait')
  }
  return controls.includes('stop') ? t('chat.stallStop') : undefined
})

/** The skills that the agent offers in this turn, the last one of each name. */
const suggestions = computed(() => [
  ...new Map(
    turn.steps.flatMap((step) =>
      step.kind === 'tool_call' && step.suggestion
        ? [[step.suggestion.name, step.suggestion] as const]
        : [],
    ),
  ).values(),
])
</script>

<template>
  <TurnSteps :turn="turn" :model="model" />
  <p v-if="notes" class="wrap-anywhere whitespace-pre-wrap">{{ notes }}</p>
  <MarkdownText v-if="liveText" :text="liveText" />
  <ErrorNote
    v-if="turn.state === 'running' && turn.stall"
    class="wrap-anywhere"
    :title="t('chat.stallWarning', { step: stallStep(turn.stall.step) })"
    :text="stallAdvice"
  />
  <template v-else-if="turn.state === 'waiting'">
    <AskingPanel
      v-if="turn.stall"
      :title="t('chat.pausedAt', { step: stallStep(turn.stall.step) })"
      icon="i-lucide-hand"
    >
      <p class="max-w-prose">
        {{
          turn.stall.reason === 'outcome_unknown' ? t('chat.pauseUnknown') : t('chat.pauseLimit')
        }}
        {{ t('chat.pauseCheck') }}
        {{ turn.stall.controls.includes('stop') ? t('chat.pauseStop') : '' }}
      </p>
    </AskingPanel>
    <ApprovalCard v-else-if="turn.approval" :approval="turn.approval" :turn-id="turn.turn_id" />
    <QuestionCard
      v-else-if="turn.question"
      :key="turn.question.id"
      :question="turn.question"
      :turn-id="turn.turn_id"
    />
    <p v-else-if="turn.looks_again_at" class="text-muted">
      {{ t('chat.planLooksAgain') }}
      <time :datetime="turn.looks_again_at">{{ clock(turn.looks_again_at) }}</time>.
    </p>
    <p v-else-if="turn.limit_looks_again_at" class="text-muted">
      {{ t('chat.limitLooksAgain') }}
      <time :datetime="turn.limit_looks_again_at">{{ until(turn.limit_looks_again_at) }}</time>.
    </p>
    <p v-else-if="turn.models_resume_at" class="text-muted">
      {{ t('chat.modelsResume') }}
      <time :datetime="turn.models_resume_at">{{ until(turn.models_resume_at) }}</time>.
    </p>
    <p v-else class="text-muted">{{ t('chat.questionClosed') }}</p>
  </template>
  <template v-else-if="turn.state === 'done'">
    <AnswerText :answer="turn.presentation?.original ?? turn.answer" />
    <SpokenAnswer
      :key="notes"
      :answer="turn.presentation?.original ?? turn.answer"
      :notes="notes"
    />
    <details v-if="turn.private_draft">
      <summary class="cursor-pointer text-sm text-muted">{{ t('chat.privateDraft') }}</summary>
      <p class="mt-2 wrap-anywhere whitespace-pre-wrap">{{ turn.private_draft }}</p>
    </details>
  </template>
  <p v-else-if="turn.state === 'stopping'" class="text-muted">{{ t('chat.turnStopping') }}</p>
  <p v-else-if="turn.state === 'stopped'" class="text-muted">{{ t('chat.turnStopped') }}</p>
  <ErrorNote
    v-else-if="turn.state === 'failed'"
    :quiet="past"
    :title="t('chat.failedTitle')"
    :text="failedTurnText(turn.code)"
  />
  <SkillSuggestion
    v-for="suggestion in suggestions"
    :key="suggestion.skill_md"
    :suggestion="suggestion"
    :team="team"
  />
</template>
