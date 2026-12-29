import type { BoardCard } from './boardMoves'
import { statuses } from './board'

/** What the page shows of the board. Empty values show everything. */
export interface BoardFilter {
  q: string
  assignee: string
  state: (typeof statuses)[number] | ''
}

/** A card without an assignee, as the address names it. */
export const nobody = 'nobody'

/** The filter lives in the page address, so a reload and a view switch keep it. */
export function filterOf(query: Record<string, unknown>): BoardFilter {
  const text = (value: unknown) => (typeof value === 'string' ? value : '')
  return {
    q: text(query.q),
    assignee: text(query.assignee),
    state: statuses.find((status) => status === query.state) ?? '',
  }
}

export function isFiltering(filter: BoardFilter) {
  return !!(filter.q.trim() || filter.assignee || filter.state)
}

export function matches(task: BoardCard, { q, assignee, state }: BoardFilter) {
  const words = q.trim().toLocaleLowerCase()
  return (
    (!words || `${task.title}\n${task.body ?? ''}`.toLocaleLowerCase().includes(words)) &&
    (!assignee || (task.assignee ?? nobody) === assignee) &&
    (!state || task.status === state)
  )
}
