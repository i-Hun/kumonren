import type { ListedConversation } from '~/types/chat'
import { pathOf } from './conversationApi'
import { language, t } from './i18n'

export type Header = 'waiting' | 'working' | 'rest'

export interface Group {
  /** `null` when there is only the rest: it needs no head. */
  header: string | null
  kind: Header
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
    { kind: 'waiting', header: t('chat.waitingForYou'), entries: waiting },
    { kind: 'working', header: t('chat.workingNow'), entries: working },
    { kind: 'rest', header: alone ? null : t('chat.everythingElse'), entries: rest },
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
      return [`${t('chat.allow')} `, step.tool, '?']
    case 'question':
      return [step.text ?? '', null, '']
    case 'tool':
      return [`${t('chat.running')} `, step.tool, '']
    case 'model':
      return [t('chat.thinking'), null, '']
    case 'paused':
      return [t('chat.paused'), null, '']
    case 'stopping':
      return [t('chat.stopping'), null, '']
  }
}

function rowFormats(locale: string) {
  return {
    relative: new Intl.RelativeTimeFormat(locale, { numeric: 'auto' }),
    today: new Intl.DateTimeFormat(locale, {
      hour: '2-digit',
      minute: '2-digit',
      hourCycle: 'h23',
    }),
    thisYear: new Intl.DateTimeFormat(locale, { day: 'numeric', month: 'short' }),
    earlier: new Intl.DateTimeFormat(locale, { day: 'numeric', month: 'short', year: 'numeric' }),
  }
}
const formats = { en: rowFormats('en-GB'), ru: rowFormats('ru') }

/** The list's clock ticks once a minute; keep the exact time beside this hint. */
export function relativeTime(iso: string, now: Date): string {
  const minutes = Math.trunc((Date.parse(iso) - now.getTime()) / 60_000)
  const format = formats[language()].relative
  if (Math.abs(minutes) < 60) return format.format(minutes, 'minute')
  if (Math.abs(minutes) < 1440) return format.format(Math.trunc(minutes / 60), 'hour')
  return format.format(Math.trunc(minutes / 1440), 'day')
}

/** The hour of today, else the date, in the time zone of the browser. */
export function rowTime(iso: string, now: Date): string {
  const time = new Date(iso)
  const format = formats[language()]
  if (time.toDateString() === now.toDateString()) return format.today.format(time)
  return (time.getFullYear() === now.getFullYear() ? format.thisYear : format.earlier).format(time)
}
