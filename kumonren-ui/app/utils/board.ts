import { randomId } from './randomId'

/** The statuses of a task, in the order of the board. */
export const statuses = [
  'todo',
  'ready',
  'running',
  'blocked',
  'review',
  'done',
  'cancelled',
] as const

export type Action =
  | 'assign'
  | 'start'
  | 'finish'
  | 'release'
  | 'accept'
  | 'send_back'
  | 'unblock'
  | 'stop'
  | 'cancel'
  | 'link'
  | 'unlink'
  | 'plan'
  | 'schedule'

/** The assignee of a task that the agent does. */
export const agent = 'agent'

/** The name behind the mark of an assignee; nobody has none. */
export function markName(
  assignee: string | null,
  team: string,
  me: { id: string; name: string } | null | undefined,
): string {
  if (assignee === null) return ''
  if (assignee === agent) return `Team ${team}`
  return assignee === me?.id ? me.name : assignee
}

/** What the hub takes for a task as it is shown. The hub still decides; this
 * only hides what it would refuse. `run` is the state of the latest turn of the
 * agent. */
export function actionsFor(
  task: { status: string; assignee: string | null; waits_for: string[] },
  me: string,
  run: string | null,
): Action[] {
  const mine = task.assignee === me
  if (task.status === 'todo' || task.status === 'ready') {
    const actions: Action[] = ['assign', 'link', 'cancel']
    if (task.waits_for.length) actions.push('unlink')
    if (task.status === 'ready' && (mine || task.assignee === agent)) actions.push('start')
    // How the agent runs a card is chosen before its start.
    if (task.assignee === agent) actions.push('plan', 'schedule')
    return actions
  }
  if (task.status === 'running') {
    if (task.assignee === agent) {
      // A turn that works is stopped, not released.
      const works = run === 'running' || run === 'waiting' || run === 'stopping'
      return works ? ['stop', 'cancel'] : ['stop', 'release', 'cancel']
    }
    return mine ? ['finish', 'release', 'cancel'] : ['release', 'cancel']
  }
  if (task.status === 'review') return ['accept', 'send_back', 'cancel']
  if (task.status === 'blocked') return ['unblock', 'cancel']
  return []
}

export function assigneeName(assignee: string | null, me: string | undefined): string {
  if (assignee === null) return 'nobody'
  if (assignee === agent) return 'the agent'
  return assignee === me ? 'me' : assignee
}

/** The idempotency keys of the presses that the hub has not answered yet. The
 * same request again carries the same key, so it changes nothing twice. */
export function retryKeys() {
  const kept = new Map<string, string>()
  return {
    of(request: unknown): string {
      const press = JSON.stringify(request)
      const key = kept.get(press) ?? randomId()
      kept.set(press, key)
      return key
    },
    /** No answer (status 0), a failed hub or an ended session leaves open whether
     * an earlier try arrived; every other answer closes the press. */
    answered(request: unknown, status: number) {
      if (status !== 0 && status < 500 && status !== 401 && status !== 403)
        kept.delete(JSON.stringify(request))
    },
  }
}
