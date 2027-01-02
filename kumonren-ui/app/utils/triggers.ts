import type { paths } from '~/types/api'
import { dateTime } from './dateTime'
import { t } from './i18n'
import { reasonText } from './outcome'

type Read<P extends '/api/v1/triggers' | '/api/v1/triggers/{id}/runs'> =
  paths[P]['get']['responses'][200]['content']['application/json']
export type Trigger = Read<'/api/v1/triggers'>['triggers'][number]
export type TriggerRun = Read<'/api/v1/triggers/{id}/runs'>['runs'][number]

/** When it starts, in words. An event has no time of its own. */
export function startsText(trigger: Trigger): string {
  if (trigger.event) return t('admin.onEvent')
  if (trigger.loop !== undefined) return loopText(trigger.loop, trigger)
  const { cron, zone, next_at: next, paused } = trigger
  const when = cron ? t('admin.repeats', { cron, zone }) : t('admin.onceOnly')
  if (next === null) return t('admin.finished', { when })
  if (paused) return when
  const date = dateTime(next)
  return cron ? t('admin.next', { when, date }) : t('admin.onceDate', { date })
}

function loopText(loop: string, { next_at: next, paused }: Trigger): string {
  if (loop !== 'active') return t('admin.loopEnded', { reason: endText(loop) })
  if (paused) return t('admin.loop')
  if (next === null) return t('admin.loopRunning')
  return t('admin.loopNext', { date: dateTime(next) })
}

/** Why a loop ended. */
function endText(code: string): string {
  if (code.startsWith('judge_')) return t('admin.loopUnchecked')
  switch (code) {
    case 'repeat_limit':
      return t('admin.loopRepeatLimit')
    case 'condition_met':
      return t('admin.loopConditionMet')
    case 'spend_limit':
      return t('admin.loopSpendLimit')
    case 'tick_failed':
      return t('admin.loopTickFailed')
    case 'tick_stopped':
      return t('admin.loopTickStopped')
    default:
      return noteText(code)
  }
}

/** Why a run was not sent. */
export function noteText(note: string): string {
  switch (note) {
    case 'stopped':
      return t('admin.stopped')
    case 'no_answer':
      return t('admin.noAnswer')
    case 'person_disabled':
      return t('admin.disabled')
    case 'not_allowed_while_away':
      return t('admin.notAway')
    case 'person_not_allowed':
      return t('admin.notAllowed')
    case 'not_in_team':
      return t('admin.notInTeam')
    case 'no_sandbox':
      return t('admin.noSandbox')
    case 'conversation_gone':
      return t('admin.conversationGone')
    case 'message_cancelled':
      return t('admin.messageCancelled')
    case 'not_accepted':
      return t('admin.notAccepted')
    default:
      return reasonText(note)
  }
}

/** Where its results go besides the conversation; nothing when they stay there. */
export function reportText(trigger: Trigger): string {
  if (trigger.destination) return t('admin.threadResults')
  if (trigger.report === 'chat') return t('admin.resultsChat')
  if (trigger.report === 'chat_if_news') return t('admin.resultsNews')
  return ''
}

function deliveryNote(note: string): string {
  switch (note) {
    case 'not_sent':
      return t('admin.chatRefused')
    case 'waits_for_you':
      return t('admin.botWaits')
    case 'no_chat':
      return t('admin.noChat')
    case 'chat_not_linked':
      return t('admin.notLinked')
    case 'joined_a_working_turn':
      return t('admin.joined')
    case 'thread_joined_a_working_turn':
      return t('admin.threadJoined')
    case 'message_cancelled':
      return t('admin.messageCancelled')
    case 'taken_back':
      return t('admin.takenBack')
    case 'destination_denied':
      return t('admin.threadDenied')
    case 'turn_failed':
      return t('admin.turnFailed')
    case 'turn_stopped':
      return t('admin.turnStopped')
    case 'files_not_sent':
      return t('admin.filesNotSent')
    case 'files_unconfirmed':
      return t('admin.filesUnconfirmed')
    default:
      return note
  }
}

/** What became of the result on its way to the chat or the thread. */
export function deliveryText(run: TriggerRun, toThread: boolean): string {
  if (run.delivery === 'delivered') return t('admin.delivered')
  if (run.delivery === 'quiet') return t('admin.quiet')
  if (run.delivery !== 'waiting' && run.delivery !== 'failed') return ''
  // The note of a thread says what got there; a sentence about your chat would contradict it.
  if (toThread && run.delivery === 'failed' && run.delivery_note)
    return deliveryNote(run.delivery_note)
  const status = run.delivery === 'waiting' ? t('admin.chatWaiting') : t('admin.failed')
  return run.delivery_note ? `${status} ${deliveryNote(run.delivery_note)}` : status
}
