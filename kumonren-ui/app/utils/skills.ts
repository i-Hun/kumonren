import { t } from './i18n'
import { teamPath } from './teamSpace'

/** The address of a skill in this application. */
export function skillPage(scope: string, name: string, rest = '', team?: string) {
  const page = `skills/${encodeURIComponent(name)}${rest}`
  return team ? { path: teamPath(team, page) } : { path: `/${page}`, query: { scope } }
}

/** The same pages for an agent, under their own address. */
export function agentPage(scope: string, name: string, rest = '', team?: string) {
  const page = `agents/${encodeURIComponent(name)}${rest}`
  return team ? { path: teamPath(team, page) } : { path: `/${page}`, query: { scope } }
}

/** A scope as people read it: a person is named, not shown by their id. */
export function scopeName(
  scope: string,
  reader: { id: string; name: string } | null | undefined,
  names?: ReadonlyMap<string, string>,
): string {
  if (!scope.startsWith('personal/')) return scope
  const id = scope.slice('personal/'.length)
  if (id === reader?.id) return reader.name
  return names?.get(id) ?? t('library.anotherPerson')
}

/** A written agent, `scope/name`, as people read it: a personal one by its name. */
export const agentWords = (agent: string) => agent.replace(/^person(al)?\/[^/]+\//, '')

/** The instructions that a new skill starts with. */
export function newInstructions(name: string): string {
  return `---\nname: ${name}\ndescription: What it is for.\n---\nWhat to do.\n`
}

export function stateWords(state: string): string {
  switch (state) {
    case 'draft':
      return t('library.draft')
    case 'in_review':
      return t('library.inReview')
    case 'published':
      return t('library.published')
    case 'rejected':
      return t('library.rejected')
    case 'waiting':
      return t('library.waiting')
    case 'taken':
      return t('library.taken')
    case 'declined':
      return t('library.declined')
    default:
      return state
  }
}
