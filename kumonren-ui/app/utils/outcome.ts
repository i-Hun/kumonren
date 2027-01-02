import { t, hasMessage } from './i18n'
import type { LeftOut } from '~/utils/skillImport'

/** What the hub said to a request. Status 0: no answer came, so nobody knows. */
export type Outcome<T> = { ok: true; data: T } | Failure

export interface Failure {
  ok: false
  status: number
  code: string
  /** Which field of the request the hub refused, if it named one. */
  field?: string
  /** Why a candidate model did not answer the check. */
  category?: string
  /** What the hub adds to that, never a secret. */
  detail?: string
  /** What is wrong, in the words of the hub. */
  problem?: string
  /** What the check of a skill found, if that is the reason. */
  findings?: Finding[]
  /** The file of a package that made the hub refuse all of it. */
  path?: string
  /** The skill that stopped the request, if the hub named one. */
  skill?: string
  /** What of a package cannot be imported, if that is all of it. */
  left_out?: LeftOut[]
}

export interface Finding {
  file: string
  code: string
  detail: string
}

interface Answered<T> {
  data?: T
  error?: unknown
  response: Response
}

export async function outcome<T>(request: Promise<Answered<T>>): Promise<Outcome<T>> {
  try {
    const { data, error, response } = await request
    if (response.ok) return { ok: true, data: data as T }
    return { ok: false, status: response.status, code: 'no_reason_given', ...reasonOf(error) }
  } catch {
    return { ok: false, status: 0, code: 'no_answer' }
  }
}

function reasonOf(body: unknown): Partial<Failure> {
  if (typeof body !== 'object' || body === null || !('error' in body)) return {}
  const { error, field, category, detail, problem, findings, path, skill, left_out } =
    body as Partial<Failure> & {
      error: unknown
    }
  return {
    code: String(error),
    ...(field && { field }),
    ...(category && { category }),
    ...(detail && { detail }),
    ...(problem && { problem }),
    ...(findings && { findings }),
    ...(path && { path }),
    ...(skill && { skill }),
    ...(left_out && { left_out }),
  }
}

/** The outcome is unknown or the hub asks to come back: the same request may be sent again. */
export function mayRepeat(status: number): boolean {
  return status === 0 || status >= 500
}

export const modelUnavailable = () => t('errors.model_unavailable')

/** The words for a code of the hub, nothing for one that has none. */
function codeWords(code: string): string | undefined {
  const key = `errors.${code}`
  if (/^[a-z_]+$/.test(code) && code !== 'field' && code !== 'refused' && hasMessage(key))
    return t(key)
}

/** Why a turn failed, in words for the codes that a person can act on. */
export const failedTurnText = (code: string): string =>
  codeWords(code) ??
  (code === 'no_reports' ? t('chat.failedCode', { code: 'no_reports' }) : t('chat.failed'))

/** A reason that is either a code of the hub or a written sentence. A single
 * word may be written too, so only `several_words` are read as a code. */
export const reasonText = (reason: string): string =>
  (reason.includes('_') && codeWords(reason)) || reason
export const invalidComparison = () => t('errors.invalid_comparison')
export const personalReviewDirective = () => t('errors.personal_review_directive')

export function problemText(failure: Omit<Failure, 'ok'>): string {
  const { code, status } = failure
  if (code === 'invalid' && failure.field) return t('errors.field', { field: failure.field })
  const words = codeWords(code)
  if (words) return words
  const field = /^invalid_(\w+)$/.exec(code)?.[1]
  return field ? t('errors.field', { field }) : t('errors.refused', { code, status })
}
