import type { components } from '~/types/api'
import { t } from './i18n'

/** An entry of the action log. Its facts are codes and numbers, which the
 * generated type does not say. */
export type AuditEntry = Omit<components['schemas']['AuditEntry'], 'facts'> & {
  facts: Record<string, string | number>
}

/** What the person wants to see. An empty field is not asked. */
export interface AuditChoice {
  team: string
  /** The id of a person. */
  person: string
  action: string
  /** Days of the reader's clock, as a `date` input gives them. Both count. */
  from: string
  to: string
}

/** The query of `/api/v1/audit` for this choice. */
export function auditQuery({ team, person, action, from, to }: AuditChoice) {
  return {
    ...(team && { team }),
    ...(person && { person }),
    ...(action && { action }),
    ...(from && { from: startOfDay(from, 0) }),
    // The hub leaves out the moment `until`, so the day after begins there.
    ...(to && { until: startOfDay(to, 1) }),
  }
}

function startOfDay(day: string, later: number): string {
  const start = new Date(`${day}T00:00`)
  // Not 24 hours: a day of the clock may be shorter or longer.
  start.setDate(start.getDate() + later)
  return start.toISOString()
}

/** Who did it, in words. `called` gives the name of a person by their id. */
export function actorName(actor: string, called: (id: string) => string): string {
  if (actor.startsWith('person/')) return called(actor.slice('person/'.length))
  if (actor === 'engine') return t('admin.engine')
  if (actor === 'installation') return t('admin.installation')
  if (actor === 'anonymous') return t('admin.anonymous')
  return actor
}

/** A target or a fact with the names of the people whose ids are in it. */
export function withNames(text: string, names: ReadonlyMap<string, string>): string {
  return text
    .split('/')
    .map((part) => names.get(part) ?? part)
    .join('/')
}

/** What to call each person by their id. Two with one name get their ids too. */
export function personLabels(names: ReadonlyMap<string, string>): Map<string, string> {
  const times = new Map<string, number>()
  for (const name of names.values()) times.set(name, (times.get(name) ?? 0) + 1)
  return new Map(
    [...names].map(([id, name]) => [id, times.get(name)! > 1 ? `${name} (${id})` : name]),
  )
}
