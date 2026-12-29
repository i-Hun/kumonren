import type { components } from '~/types/api'
import { dateTime } from './dateTime'
import { t } from './i18n'

/** A record with its place: a team, or `null` for one's own. */
export type MemoryRecord = components['schemas']['Memory'] & { team: string | null }

/** Who wrote it and when, for the reader `me`. */
export function originText(record: MemoryRecord, me: string | undefined): string {
  const { kind, author } = record.origin
  const mine = author === me
  const when = dateTime(record.created_at)
  if (mine) {
    if (kind === 'agent') return t('library.ownAgentOrigin', { when })
    if (kind === 'shared') return t('library.sharedByYou', { when })
    return t('library.ownOrigin', { when })
  }
  const name = record.author_name ?? t('library.formerAuthor')
  if (kind === 'agent') return t('library.agentOrigin', { name, when })
  if (kind === 'shared') return t('library.sharedBy', { name, when })
  return t('library.otherOrigin', { name, when })
}

/** The first words of a record, to tell its buttons from those of another. */
export function excerpt(text: string): string {
  const line = text.replace(/\s+/g, ' ').trim()
  return line.length > 40 ? `${line.slice(0, 40)}…` : line
}
