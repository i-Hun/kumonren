import type { components } from '~/types/api'
import type { Failure } from '~/utils/outcome'
import { numberText, t } from './i18n'

export type SkillImport = components['schemas']['SkillImport']
export type LeftOut = components['schemas']['SkillLeftOut']

/** The largest archive that the hub takes, in bytes. */
export const archiveLimit = 10_000_000

const reasons: Record<LeftOut['reason'], () => string> = {
  script: () => t('library.skipScript'),
  hook: () => t('library.skipHook'),
  local_server: () => t('library.skipLocalServer'),
  unreadable_server: () => t('library.skipUnreadableServer'),
  unreadable_manifest: () => t('library.skipUnreadableManifest'),
  too_many_servers: () => t('library.skipTooManyServers'),
  report_cut: () => t('library.skipReportCut'),
  link: () => t('library.skipLink'),
  not_text: () => t('library.skipNotText'),
  bad_path: () => t('library.skipBadPath'),
  format: () => t('library.skipFormat'),
  empty: () => t('library.skipEmpty'),
  outside_skill: () => t('library.skipOutsideSkill'),
  unreadable_instructions: () => t('library.skipUnreadableInstructions'),
  no_name: () => t('library.skipNoName'),
  same_name: () => t('library.skipSameName'),
  too_many_files: () => t('library.skipTooManyFiles'),
  too_large: () => t('library.skipTooLarge'),
  draft_exists: () => t('library.skipDraftExists'),
}

/** One line of what did not come in. Without a path it is about the package. */
export function leftOutText({ path, reason }: LeftOut): string {
  // A newer hub may know a reason that this page does not.
  return t('library.excludedReason', {
    path: path || t('library.package'),
    reason: Object.hasOwn(reasons, reason)
      ? reasons[reason]()
      : String(reason).replaceAll('_', ' '),
  })
}

const refusals: Record<string, () => string> = {
  forbidden: () => t('library.refuseForbidden'),
  unknown_scope: () => t('library.refuseUnknownScope'),
  commit_required: () => t('library.refuseCommitRequired'),
  invalid_url: () => t('library.refuseInvalidUrl'),
  host_not_allowed: () => t('library.refuseHostNotAllowed'),
  private_address: () => t('library.refusePrivateAddress'),
  not_found_at_source: () => t('library.refuseNotFoundAtSource'),
  source_refused: () => t('library.refuseSourceRefused'),
  source_unreachable: () => t('library.refuseSourceUnreachable'),
  too_large: () => t('library.refuseTooLarge'),
  too_many_files: () => t('library.refuseTooManyFiles'),
  unsupported_archive: () => t('library.refuseUnsupportedArchive'),
  corrupt_archive: () => t('library.refuseCorruptArchive'),
  invalid_archive: () => t('library.refuseInvalidArchive'),
  path_escape: () => t('library.refusePathEscape'),
  same_path: () => t('library.refuseSamePath'),
  unreadable_path: () => t('library.refuseUnreadablePath'),
  too_many_skills: () => t('library.refuseTooManySkills'),
  nothing_to_import: () => t('library.refuseNothingToImport'),
}

/** Why the hub imported nothing, in plain words. */
export function importProblem(failure: Omit<Failure, 'ok'>): string {
  // A request over the limit gets no reason, only this status.
  const code = failure.status === 413 ? 'too_large' : failure.code
  if (!Object.hasOwn(refusals, code)) return problemText(failure)
  const reason = refusals[code]!()
  return failure.path ? t('library.refusalPath', { reason, path: failure.path }) : reason
}

/** Where a package came from. */
export function sourceText({ kind, url, path }: SkillImport['source']): string {
  const from = kind === 'git' ? url : t('library.uploadedArchive')
  return path ? t('library.sourceDirectory', { from, path }) : from
}

export function importCounts({ skills, left_out }: SkillImport): string {
  const drafts = t('library.draftCount', { n: numberText(skills.length) }, skills.length)
  return t('library.importCounts', { drafts, excluded: numberText(left_out.length) })
}

/** The bytes of a file as the hub takes them. Fails if the file cannot be read. */
export function base64Of(file: Blob): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader()
    reader.onerror = () => reject(reader.error ?? new Error('not read'))
    // `data:TYPE;base64,BYTES`
    reader.onload = () => resolve(String(reader.result).split(',')[1] ?? '')
    reader.readAsDataURL(file)
  })
}
