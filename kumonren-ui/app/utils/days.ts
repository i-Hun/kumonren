import type { ListedConversation } from '~/types/chat'

export type Day = 'Today' | 'Yesterday' | 'Earlier'

/**
 * The conversations, newest first, by the day of their last message in the time
 * zone of the browser. A clock behind that of the hub puts none into the future.
 */
export function byDay(entries: ListedConversation[], now: Date) {
  // By the calendar: a day may have 23 or 25 hours.
  const midnight = (daysAgo: number) =>
    new Date(now.getFullYear(), now.getMonth(), now.getDate() - daysAgo).getTime()
  const [today, yesterday] = [midnight(0), midnight(1)]
  const dayOf = ({ last_message_at }: ListedConversation): Day => {
    const time = Date.parse(last_message_at)
    if (time >= today) return 'Today'
    return time >= yesterday ? 'Yesterday' : 'Earlier'
  }
  const days: Day[] = ['Today', 'Yesterday', 'Earlier']
  return days
    .map((day) => ({ day, entries: entries.filter((entry) => dayOf(entry) === day) }))
    .filter((group) => group.entries.length > 0)
}
