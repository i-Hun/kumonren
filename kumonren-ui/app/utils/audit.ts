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

/** The log reuses access lists, but only namesakes need their short ids here. */
export function personLabels(access: ReadonlyMap<string, string>): Map<string, string> {
  const names = new Map<string, string>()
  const first = new Map<string, string>()
  for (const [id, label] of access) {
    const suffix = ` (${id.slice(0, 8)})`
    const name = label.endsWith(suffix) ? label.slice(0, -suffix.length) : label
    const key = name.trim().toLowerCase()
    const other = first.get(key)
    if (other === undefined) {
      first.set(key, id)
      names.set(id, name)
    } else {
      names.set(other, access.get(other)!)
      names.set(id, label)
    }
  }
  return names
}
