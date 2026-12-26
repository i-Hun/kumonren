import type { ListedConversation } from '~/types/chat'
import { pathOf } from './conversationApi'

export type Header = 'Waiting for you' | 'Working now' | 'Everything else'

export interface Group {
  /** `null` when there is only the rest: it needs no head. */
  header: Header | null
  entries: ListedConversation[]
}

const newestFirst = (one: ListedConversation, other: ListedConversation) =>
  Date.parse(other.last_message_at) - Date.parse(one.last_message_at)

/**
 * The loaded conversations and those with a running turn, each once. Of one that
 * is in both, the running one is believed: every refresh brings it.
 */
export function grouped(entries: ListedConversation[], active: ListedConversation[]): Group[] {
  const all = new Map(entries.map((entry) => [pathOf(entry), entry]))
  for (const entry of active) all.set(pathOf(entry), entry)
  const loaded = new Set(entries.map(pathOf))
  const inState = (state: ListedConversation['state']) =>
    [...all.values()].filter((entry) => entry.state === state).sort(newestFirst)
  const waiting = inState('waiting')
  const working = inState('working')
  // One that only ran has no place by time among the loaded ones.
  const rest = [...all.values()].filter(
    (entry) => entry.state !== 'waiting' && entry.state !== 'working' && loaded.has(pathOf(entry)),
  )
  const alone = waiting.length === 0 && working.length === 0
  const groups: Group[] = [
    { header: 'Waiting for you', entries: waiting },
    { header: 'Working now', entries: working },
    { header: alone ? null : 'Everything else', entries: rest },
  ]
  return groups.filter((group) => group.entries.length > 0)
}

/**
 * The loaded conversations after a new first page. Those older than its end stay:
 * they are of later pages. A newer one that it lacks was removed elsewhere.
 */
export function mergedFirstPage(
  old: ListedConversation[],
  first: ListedConversation[],
  next: string | null,
): ListedConversation[] {
  const end = first.at(-1)
  if (next === null || !end) return first
  const fresh = new Set(first.map(pathOf))
  return [
    ...first,
    ...old.filter((entry) => !fresh.has(pathOf(entry)) && newestFirst(end, entry) <= 0),
  ]
}

/** What a step says: the words before the name of the tool, the name and the rest. */
export function stepParts(
  step: NonNullable<ListedConversation['step']>,
): [string, string | null, string] {
  switch (step.kind) {
    case 'approval':
      return ['Allow ', step.tool, '?']
    case 'question':
      return [step.text ?? '', null, '']
    case 'tool':
      return ['Running ', step.tool, '']
    case 'model':
      return ['Thinking', null, '']
    case 'paused':
      return ['Paused', null, '']
    case 'stopping':
      return ['Stopping', null, '']
  }
}

const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec']

/** The hour of today, else the date, in the time zone of the browser. */
export function rowTime(iso: string, now: Date): string {
  const time = new Date(iso)
  if (time.toDateString() === now.toDateString()) {
    const two = (part: number) => String(part).padStart(2, '0')
    return `${two(time.getHours())}:${two(time.getMinutes())}`
  }
  const date = `${time.getDate()} ${months[time.getMonth()]}`
  return time.getFullYear() === now.getFullYear() ? date : `${date} ${time.getFullYear()}`
}
