import type { paths } from '~/types/api'
import { dateTime } from './dateTime'

type Read<P extends '/api/v1/triggers' | '/api/v1/triggers/{id}/runs'> =
  paths[P]['get']['responses'][200]['content']['application/json']
export type Trigger = Read<'/api/v1/triggers'>['triggers'][number]
export type TriggerRun = Read<'/api/v1/triggers/{id}/runs'>['runs'][number]

/** When it starts, in words. An event has no time of its own. */
export function startsText(trigger: Trigger): string {
  if (trigger.event) return 'Starts on each event of a program.'
  const { cron, zone, next_at: next, paused } = trigger
  const when = cron ? `Repeats at "${cron}" in ${zone}.` : 'Once.'
  if (next === null) return `${when} Nothing is left to start.`
  if (paused) return when
  return cron ? `${when} Next on ${dateTime(next)}.` : `Once, on ${dateTime(next)}.`
}

const notes: Record<string, string> = {
  stopped: 'It was paused before this was sent.',
  no_answer: 'The hub got no answer for too long.',
  person_disabled: 'Your account was shut.',
  not_allowed_while_away: 'Kumonren may not work while you are away.',
  person_not_allowed: 'Your sign-in no longer allows this.',
  not_in_team: 'You are not in the team any more.',
  no_sandbox: 'This hub has no sandboxes.',
  conversation_gone: 'The conversation is not there any more.',
  message_cancelled: 'The message was cancelled.',
  not_accepted: 'The agent did not take the message.',
}

/** Why a run was not sent. */
export function noteText(note: string): string {
  return notes[note] ?? note
}
