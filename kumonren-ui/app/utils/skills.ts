import { t } from './i18n'

/** The address of a skill in this application. */
export function skillPage(scope: string, name: string, rest = '') {
  return { path: `/skills/${encodeURIComponent(name)}${rest}`, query: { scope } }
}

/** The same pages for an agent, under their own address. */
export function agentPage(scope: string, name: string, rest = '') {
  return { path: `/agents/${encodeURIComponent(name)}${rest}`, query: { scope } }
}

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
