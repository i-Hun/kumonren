import type { components } from '~/types/api'
import { language } from './i18n'
import { dollarInput, parseDollars } from './money'

type Plan = components['schemas']['Plan']
export type PlanRequest = components['schemas']['PlanRequest']

/** The plan of a card as the form holds it: what the person typed. */
export interface PlanDraft {
  mode: Plan['mode']
  criterion: string
  command: string
  cycles: string
  /** Dollars. */
  budget: string
  /** Local time, as a `datetime-local` input gives it. */
  deadline: string
}

export function emptyDraft(): PlanDraft {
  return { mode: 'classic', criterion: '', command: '', cycles: '20', budget: '', deadline: '' }
}

export function draftOf(plan: Plan): PlanDraft {
  if (plan.mode === 'classic') return emptyDraft()
  return {
    mode: 'goal',
    criterion: plan.criterion ?? '',
    command: plan.check_command ?? '',
    cycles: String(plan.max_cycles ?? ''),
    budget: dollarInput(plan.budget_micro),
    deadline: plan.deadline === null ? '' : localInput(plan.deadline),
  }
}

/** Unix seconds of a local time, or null. */
export function unixSeconds(local: string): number | null {
  const millis = new Date(local).getTime()
  return Number.isNaN(millis) ? null : Math.floor(millis / 1000)
}

export function localInput(seconds: number): string {
  const at = new Date(seconds * 1000)
  const two = (number: number) => String(number).padStart(2, '0')
  const day = `${at.getFullYear()}-${two(at.getMonth() + 1)}-${two(at.getDate())}`
  const minute = `${day}T${two(at.getHours())}:${two(at.getMinutes())}`
  return at.getSeconds() ? `${minute}:${two(at.getSeconds())}` : minute
}

export function timeText(seconds: number): string {
  return new Date(seconds * 1000).toLocaleString(language())
}

/** What the hub gets, or the field that is no number or time. The hub judges the
 * values; only what cannot be sent is refused here. */
export function planRequest(draft: PlanDraft): { plan: PlanRequest } | { field: string } {
  if (draft.mode === 'classic') return { plan: { mode: 'classic' } }
  const given = <T>(text: string, read: (text: string) => T | null) =>
    text.trim() === '' ? null : (read(text) ?? undefined)
  const cycles = given(draft.cycles, (text) => (/^\s*\d+\s*$/.test(text) ? Number(text) : null))
  if (cycles === undefined) return { field: 'max_cycles' }
  const budget = given(draft.budget, parseDollars)
  if (budget === undefined) return { field: 'budget_micro' }
  const deadline = given(draft.deadline, unixSeconds)
  if (deadline === undefined) return { field: 'deadline' }
  return {
    plan: {
      mode: 'goal',
      criterion: draft.criterion,
      check_command: draft.command.trim() === '' ? null : draft.command,
      max_cycles: cycles,
      budget_micro: budget,
      deadline,
    },
  }
}
