import type { components } from '~/types/api'
import { dateTime } from './dateTime'

/** A record with its place: a team, or `null` for one's own. */
export type MemoryRecord = components['schemas']['Memory'] & { team: string | null }

/** Who wrote it and when, for the reader `me`. */
export function originText(record: MemoryRecord, me: string | undefined): string {
  const { kind, author } = record.origin
  const mine = author === me
  const name = record.author_name ?? 'somebody who is gone'
  const when = dateTime(record.created_at)
  if (kind === 'agent') {
    return `Written by ${mine ? 'your agent' : `the agent of ${name}`} on ${when}.`
  }
  const verb = kind === 'shared' ? 'Shared' : 'Written'
  return `${verb} by ${mine ? 'you' : name} on ${when}.`
}

/** The first words of a record, to tell its buttons from those of another. */
export function excerpt(text: string): string {
  const line = text.replace(/\s+/g, ' ').trim()
  return line.length > 40 ? `${line.slice(0, 40)}…` : line
}
