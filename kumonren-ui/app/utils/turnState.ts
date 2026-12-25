import type { Step, Turn } from '~/types/chat'

/** The turn goes on: it can be stopped, and there is more to come. */
export function isLive(turn: Turn): boolean {
  return turn.state === 'running' || turn.state === 'waiting' || turn.state === 'stopping'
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

/** What stands above the list of steps. */
export function stepsTitle(turn: Turn, cost: string): string {
  const count = (steps: number) => (steps === 1 ? '1 step' : `${steps} steps`)
  if (turn.state === 'running') return `Working, ${count(turn.steps.filter(isOver).length)} done`
  if (isLive(turn)) return `${count(turn.steps.length)} so far, ${cost}`
  return `${count(turn.steps.length)}, ${cost}`
}

/** The time of day, as this person writes it. */
export function clock(time: string): string {
  return new Date(time).toLocaleTimeString(undefined, { timeStyle: 'short' })
}
