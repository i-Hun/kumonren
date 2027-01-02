import type { Step, Turn } from '~/types/chat'
import { dateTime } from './dateTime'
import { language, numberText, t } from './i18n'

/** The turn goes on: it can be stopped, and there is more to come. */
export function isLive(turn: Turn): boolean {
  return turn.state === 'running' || turn.state === 'waiting' || turn.state === 'stopping'
}

/** The person has to answer now: the turn waits for nothing that comes by itself. */
export function asksNow(turn: Turn): boolean {
  return (
    turn.state === 'waiting' &&
    !turn.looks_again_at &&
    !turn.limit_looks_again_at &&
    !turn.models_resume_at
  )
}

/** The step has an end, whatever it was. */
export function isOver(step: Step): boolean {
  switch (step.kind) {
    case 'model_call':
      return step.outcome !== 'not_yet'
    case 'tool_call':
      return !['started', 'not_yet', 'held'].includes(step.outcome)
    case 'document_read':
    case 'approval':
      return true
  }
}

/** How many steps there are, also while only some of them are read. */
function total(turn: Turn, steps: Step[]): number {
  return Math.max(turn.step_count, steps.at(-1)?.number ?? 0)
}

function completed(turn: Turn, steps: Step[]): number {
  return total(turn, steps) - steps.filter((step) => !isOver(step)).length
}

/** What stands above the list of steps. */
export function stepsTitle(turn: Turn, steps: Step[], cost: string): string {
  if (turn.state === 'running' && !turn.stall) {
    const count = completed(turn, steps)
    return t('chat.workingSteps', { n: numberText(count) }, count)
  }
  const count = total(turn, steps)
  const params = { n: numberText(count), cost }
  return isLive(turn) ? t('chat.stepsSoFar', params, count) : t('chat.steps', params, count)
}

/** The time of day, as this person writes it. */
export function clock(time: string): string {
  return new Date(time).toLocaleTimeString(language(), { timeStyle: 'short' })
}

/** Translate the hub's progress markers, not tool names such as search or send. */
export function stallStep(step: string): string {
  switch (step) {
    case 'starting':
      return t('chat.stallStarting')
    case 'continuing':
      return t('chat.stallContinuing')
    case 'input':
      return t('chat.stallInput')
    case 'model':
      return t('chat.stallModel')
    case 'answer':
      return t('chat.stallAnswer')
    case 'context':
      return t('chat.stallContext')
    case 'summary':
      return t('chat.stallSummary')
    case 'tool':
      return t('chat.stallTool')
    case 'tool_result':
      return t('chat.stallToolResult')
    case 'mcp':
      return t('chat.stallMcp')
    default:
      return step
  }
}

/** The step that goes on, and how many are done. */
export function doingNow(turn: Turn, steps: Step[]): string {
  const count = completed(turn, steps)
  const done = t('chat.stepsDone', { n: numberText(count) }, count)
  const step = steps.findLast((step) => !isOver(step))
  if (step?.kind === 'model_call') return `${step.model}, ${done}`
  if (step?.kind === 'tool_call') return `${step.name}, ${done}`
  return done
}

/** The end of a wait: the time of day, with the date if that is another day. */
export function until(time: string, now = new Date()): string {
  const end = new Date(time)
  if (end.toDateString() === now.toDateString()) return clock(time)
  return dateTime(time)
}
