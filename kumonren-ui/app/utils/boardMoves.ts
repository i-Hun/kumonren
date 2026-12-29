import { t } from './i18n'
import type { components } from '~/types/api'
import type { OrderRequest } from '~/composables/useTeamBoard'
import { actionsFor, agent } from './board'
import { noticeText } from './notice'

export type BoardCard = components['schemas']['BoardTask'] | components['schemas']['Task']
export type Lane = OrderRequest['column']
export const laneTitles = {
  get draft() {
    return t('personalBoard.drafts')
  },
  get todo() {
    return t('boards.todoLane')
  },
  get running() {
    return t('boards.runningLane')
  },
  get blocked() {
    return t('boards.blockedLane')
  },
  get review() {
    return t('boards.reviewLane')
  },
  get done() {
    return t('boards.doneLane')
  },
  get cancelled() {
    return t('boards.cancelledLane')
  },
} satisfies Record<Lane, string>
export const moveLabels = {
  get draft() {
    return t('personalBoard.saveAsDraft')
  },
  get take() {
    return t('personalBoard.assignToMe')
  },
  get start() {
    return t('boards.start')
  },
  get stop() {
    return t('boards.stop')
  },
  get release() {
    return t('boards.release')
  },
  get finish() {
    return t('boards.finish')
  },
  get accept() {
    return t('boards.accept')
  },
  get send_back() {
    return t('boards.sendBack')
  },
  get unblock() {
    return t('boards.unblock')
  },
}
export type LaneAction = keyof typeof moveLabels
export type BoardMove = { task: BoardCard } & ({ action: LaneAction } | { order: OrderRequest })

export function laneOf(task: BoardCard, personal: boolean): Lane {
  if (personal && task.assignee === 'draft' && (task.status === 'ready' || task.status === 'todo'))
    return 'draft'
  return task.status === 'ready' ? 'todo' : task.status
}

/** Stop also handles an agent between turns; the hub releases that attempt. */
export function laneMoves(
  task: Pick<BoardCard, 'status' | 'assignee' | 'waits_for' | 'review_required'>,
  me: string,
  personal = false,
) {
  const moves: Partial<Record<Lane, LaneAction>> = {}
  const actions = actionsFor(task, me, null, personal)
  if (personal && actions.includes('assign')) {
    if (task.assignee === 'draft') moves.todo = 'take'
    else moves.draft = 'draft'
  }
  if (actions.includes('start')) moves.running = 'start'
  if (actions.includes('stop')) moves.todo = 'stop'
  else if (actions.includes('release')) moves.todo = 'release'
  if (actions.includes('finish')) moves[task.review_required ? 'review' : 'done'] = 'finish'
  if (actions.includes('accept')) moves.done = 'accept'
  if (actions.includes('send_back')) moves.todo = 'send_back'
  if (actions.includes('unblock')) moves.todo = 'unblock'
  return moves
}

export function moveRequest(
  task: BoardCard,
  action: Exclude<LaneAction, 'take' | 'draft'>,
  text: string,
): ActionRequest {
  const revision = task.revision
  if (action === 'start') {
    const { assignment, model } = task
    return { action, revision, assignment, ...(task.assignee === agent && model && { model }) }
  }
  if (action === 'finish') return { action, revision, result: text }
  if (action === 'send_back') return { action, revision, note: text }
  return { action, revision }
}

/** The request of a move; taking a card and saving a draft are assignments. */
export function laneRequest(
  task: BoardCard,
  action: LaneAction,
  text: string,
  me: string,
): ActionRequest {
  if (action === 'take' || action === 'draft') {
    const assignee = action === 'take' ? me : 'draft'
    return { action: 'assign', assignee, assignment: task.assignment }
  }
  return moveRequest(task, action, text)
}

export function needsConfirmation(task: BoardCard, action: LaneAction) {
  return (
    action === 'finish' || action === 'send_back' || (action === 'start' && task.assignee === agent)
  )
}

export function taskHold(task: BoardCard, byId: ReadonlyMap<string, BoardCard>): string {
  if (task.asks === 'approval') return t('boards.waitingApproval')
  if (task.asks === 'question') return t('boards.hasQuestion')
  if ('lease_expired' in task && task.lease_expired) return t('personalBoard.leaseHold')
  if (task.block) return noticeText(task.block.note, task.block.code)
  if (task.status === 'review') return t('boards.reviewNeeded')
  if (task.status !== 'todo') return ''
  if (!task.waits_for.length) return t('boards.waitingDependencies')
  const waiting: string[] = []
  for (const id of task.waits_for) {
    const parent = byId.get(id)
    if (parent?.status !== 'done') waiting.push(parent?.title ?? id)
  }
  return waiting.length ? t('boards.waitingFor', { tasks: waiting.join(', ') }) : ''
}
