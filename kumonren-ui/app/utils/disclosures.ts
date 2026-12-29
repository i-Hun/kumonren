import type { components } from '~/types/api'
import type { Turn } from '~/types/chat'
import { numberText, t } from '~/utils/i18n'

function failure({ code, params }: components['schemas']['PlanStopReason']): string {
  switch (code) {
    case 'outcome_unknown':
      return t('disclosures.unknown')
    case 'tool_error':
      return t('disclosures.toolError', params)
    case 'tool_silent':
      return t('disclosures.toolSilent')
    case 'tool_needs_input':
      return t('disclosures.toolNeedsInput')
    case 'hidden_error':
      return t('disclosures.hiddenError')
    case 'hidden_answer':
      return t('disclosures.hiddenAnswer')
    case 'too_large':
      return t('disclosures.tooLarge', params)
    case 'gateway_failed':
      return t('disclosures.gatewayFailed')
    case 'gateway_unclear':
      return t('disclosures.gatewayUnclear')
    case 'refused':
      return t('disclosures.refused', params)
    case 'rejected':
      return t('disclosures.rejected', params)
    case 'no_answer':
      return t('disclosures.noAnswer', params)
    case 'unchanged':
      return params.place
        ? t('disclosures.unchanged', params)
        : t('disclosures.unchangedAnswer', params)
    case 'missing':
      return params.place
        ? t('disclosures.missing', params)
        : t('disclosures.missingAnswer', params)
    case 'mismatch':
      return params.place
        ? t('disclosures.mismatch', params)
        : t('disclosures.mismatchAnswer', params)
    case 'other':
      return params.text
  }
}

export function disclosure(note: components['schemas']['TurnNote']): string {
  switch (note.kind) {
    case 'spare':
      return t('disclosures.spare', { model: note.model })
    case 'spare_step':
      return t('disclosures.spareStep', { model: note.model })
    case 'unanswered':
      return t('disclosures.unanswered', { question: note.question, fallback: note.fallback })
    case 'plan': {
      const counts = { done: numberText(note.done), calls: numberText(note.calls) }
      if (note.done === note.calls) return t('disclosures.complete', counts)
      if (!note.reason) return t('disclosures.ended', counts)
      return t('disclosures.stopped', {
        call: numberText(note.done + 1),
        calls: counts.calls,
        tool: note.tool,
        reason: failure(note.reason),
      })
    }
  }
}

/** The models that stood in for the one of the turn so far, each once. */
function standIns(turn: Turn): string[] {
  const names = turn.steps.flatMap((step) =>
    step.kind === 'model_call' && step.spare && step.outcome === 'answered' ? [step.model] : [],
  )
  return [...new Set(names)]
}

/**
 * What the hub says above the answer of a finished turn, and the models that
 * stood in, also before its end. The steps of an older answer name them too.
 */
export function notesOf(turn: Turn): string | undefined {
  const notes = (turn.state === 'done' && turn.presentation?.notes) || []
  const told = notes.some((note) => note.kind === 'spare' || note.kind === 'spare_step')
  const steps = told ? [] : standIns(turn).map((model) => t('disclosures.spareStep', { model }))
  return [...steps, ...notes.map(disclosure)].join('\n') || undefined
}
