import { numberText, t } from './i18n'
import type { paths } from '~/types/api'

export type AutonomySettings =
  paths['/api/v1/autonomy']['get']['responses'][200]['content']['application/json']
export type Aspect = AutonomySettings['aspects'][number]
export type AspectValue = Aspect['value']
export type ConversationMode =
  paths['/api/v1/sessions/{name}/autonomy']['get']['responses'][200]['content']['application/json']['mode']

/** The levels, from the most questions to none. */
export const modes = ['limited', 'full', 'yolo'] as const satisfies AutonomySettings['mode'][]

export function modeName(mode: NonNullable<ConversationMode>): string {
  return mode === 'ask' ? t('autonomy.askAll') : t(`autonomy.${mode}`)
}

/** A mode with what the person changed in it, if anything. */
export function modeWithChanges(mode: NonNullable<ConversationMode>, changes: number): string {
  const name = modeName(mode)
  if (changes === 0) return name
  return t('autonomy.modeChanges', { mode: name, n: numberText(changes) }, changes)
}
