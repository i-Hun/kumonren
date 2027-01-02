import type { components } from '~/types/api'
import { t } from './i18n'
import { reasonText } from './outcome'

type Code = components['schemas']['Attempt']['note_code']

/** How the hub begins the note about a judge, before the code of its failure. */
const judgeFailed = 'goal: the judge failed: '

/** A note of a card or an attempt. Only the hub's code says that the hub wrote
 * it; written words are shown as they are, whatever they say. Without a code of
 * its own the hub leaves the bare code of the failed turn. */
export function noticeText(note: string, code: Code): string {
  if (code?.startsWith('review_')) return t(`reviewStops.${code.slice('review_'.length)}`)
  switch (code) {
    case 'model_not_selected':
      return t('personalBoard.modelNotSelected')
    case 'model_unavailable':
      return t('personalBoard.modelRetired')
    case 'model_no_answer':
      return t('personalBoard.modelNoAnswer')
    case 'agent_needs_input':
      return t('personalBoard.needsInput')
    case 'run_stopped':
      return t('personalBoard.runStopped')
    case 'conversation_used':
      return t('personalBoard.roomTaken')
    case 'conversation_not_opened':
      return t('personalBoard.notOpened')
    case 'conversation_deleted':
      return t('personalBoard.deleted')
    case 'failed_after_actions':
      return t('personalBoard.failedAfterActions', { reason: reasonText(note) })
    case 'restored':
      return t('personalBoard.restored')
    case 'agent_quarantined':
      return t('personalBoard.quarantined')
    case 'part_stopped':
      return t('personalBoard.partStopped')
    case 'agent_gone':
      return t('personalBoard.agentGone')
    case 'card_files_not_copied':
      return t('boardTools.filesNotCopied')
    default: {
      if (!note.startsWith(judgeFailed)) return reasonText(note)
      const suffix = note.slice(judgeFailed.length)
      const reason = reasonText(suffix)
      return reason === suffix ? note : `${t('boards.judgeFailed')}: ${reason}`
    }
  }
}

/** The note of an attempt: what was written, then the review stop that the hub
 * says it appended, each in its own words. */
export function attemptNote(attempt: components['schemas']['Attempt']): string {
  const note = attempt.note ?? ''
  const stop = attempt.review_stop
  if (!stop || !note.endsWith(stop.note)) return noticeText(note, attempt.note_code)
  const written = note.slice(0, -stop.note.length).replace(/\n$/, '')
  const stopped = noticeText(stop.note, stop.code)
  return written ? `${noticeText(written, attempt.note_code)}\n${stopped}` : stopped
}
