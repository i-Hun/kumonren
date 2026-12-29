import type { components } from '~/types/api'

type Own = components['schemas']['CuratorOwnSettings']

export const curatorSwitches = ['curation', 'merging', 'rebuild'] as const
export const curatorNumbers = [
  'limit_bytes',
  'target_bytes',
  'every_hours',
  'stale_days',
  'archive_days',
] as const

/** The form of the settings. An empty number is unset. */
export type CuratorDraft = Pick<Own, (typeof curatorSwitches)[number]> &
  Record<(typeof curatorNumbers)[number], string> & { model: string }

// A choice of a list cannot be empty, and a model may have any name.
export const inheritChoice = 'inherit'
export const defaultChoice = 'default'
export const modelChoice = (name: string) => `model:${name}`

export function curatorDraft(own: Own): CuratorDraft {
  const { curation, merging, rebuild } = own
  const text = (value: number | null) => (value === null ? '' : String(value))
  return {
    curation,
    merging,
    rebuild,
    limit_bytes: text(own.limit_bytes),
    target_bytes: text(own.target_bytes),
    every_hours: text(own.every_hours),
    stale_days: text(own.stale_days),
    archive_days: text(own.archive_days),
    model: own.model === null ? inheritChoice : own.model ? modelChoice(own.model) : defaultChoice,
  }
}

/** Every field, null for unset. */
export function curatorOwn(draft: CuratorDraft): Own {
  const number = (value: string) => (value === '' ? null : Number(value))
  return {
    curation: draft.curation,
    merging: draft.merging,
    rebuild: draft.rebuild,
    limit_bytes: number(draft.limit_bytes),
    target_bytes: number(draft.target_bytes),
    every_hours: number(draft.every_hours),
    stale_days: number(draft.stale_days),
    archive_days: number(draft.archive_days),
    model:
      draft.model === inheritChoice
        ? null
        : draft.model === defaultChoice
          ? ''
          : draft.model.slice(modelChoice('').length),
  }
}
