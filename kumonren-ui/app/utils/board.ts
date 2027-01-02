import type { BoardPeople } from '~/composables/useBoardPeople'
import type { BoardAdapter } from '~/composables/useTeamBoard'
import { t } from './i18n'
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

export function taskStatus(status: (typeof statuses)[number]): string {
  switch (status) {
    case 'todo':
      return t('boards.statusTodo')
    case 'ready':
      return t('boards.statusReady')
    case 'running':
      return t('boards.statusRunning')
    case 'blocked':
      return t('boards.statusBlocked')
    case 'review':
      return t('boards.statusReview')
    case 'done':
      return t('boards.statusDone')
    case 'cancelled':
      return t('boards.statusCancelled')
  }
}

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

/** The choice of a colleague before one is chosen. */
export const colleague = 'colleague'

/** The name behind the mark of an assignee; nobody has none. */
export function markName(
  assignee: string | null,
  { agentName, people }: Pick<BoardAdapter, 'agentName' | 'people'>,
): string {
  if (assignee === null) return ''
  return assignee === agent ? agentName : people.nameOf(assignee)
}

/** What the hub takes for a task as it is shown. The hub still decides; this
 * only hides what it would refuse. `run` is the state of the latest turn of the
 * agent. */
export function actionsFor(
  task: { status: string; assignee: string | null; waits_for: string[] },
  me: string,
  run: string | null,
  personal = false,
): Action[] {
  const mine = task.assignee === me
  if (task.status === 'todo' || task.status === 'ready') {
    const actions: Action[] = ['assign', 'link', 'cancel']
    if (task.waits_for.length) actions.push('unlink')
    const manualAgent = !personal && task.assignee === agent
    if (task.status === 'ready' && (mine || manualAgent)) actions.push('start')
    if (manualAgent) actions.push('plan')
    if (task.assignee === agent) actions.push('schedule')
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

export function taskAssignees(personal: boolean, me: string) {
  return [
    personal
      ? { value: 'draft', label: t('personalBoard.draft') }
      : { value: 'nobody', label: t('boards.nobodyOption') },
    { value: me, label: t('boards.meOption') },
    { value: agent, label: t('boards.agentOption') },
  ]
}

/** An old assignment may still have a name without being a choice. */
export function canAssign(board: BoardAdapter, me: string, value: string) {
  return (
    !!value &&
    (taskAssignees(board.personal, me).some((item) => item.value === value) ||
      board.people.colleagues.value.some((item) => item.value === value))
  )
}

export function assigneeName(assignee: string | null, people: BoardPeople, personal = false) {
  if (assignee === null) return personal ? t('personalBoard.chatPlan') : t('boards.nobody')
  if (personal && assignee === 'draft') return t('personalBoard.draft')
  if (assignee === agent) return t('boards.agent')
  return assignee === people.me() ? t('boards.me') : people.nameOf(assignee)
}

/** The idempotency keys of the presses that the hub has not answered yet. The
 * same request again carries the same key, so it changes nothing twice. */
export function retryKeys() {
  const kept = new Map<string, string>()
  return {
    clear() {
      kept.clear()
    },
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

/** How many of the parts of a card are done, when all of them are loaded. */
export function partsDone(
  task: { waits_for: string[] },
  byId: ReadonlyMap<string, { status: string }>,
): string {
  const parts = task.waits_for.flatMap((id) => byId.get(id) ?? [])
  if (!parts.length || parts.length < task.waits_for.length) return ''
  const done = parts.filter((part) => part.status === 'done').length
  return t('boards.partsDone', { done, total: parts.length })
}
