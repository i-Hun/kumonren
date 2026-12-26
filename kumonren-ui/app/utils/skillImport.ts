import type { components } from '~/types/api'
import type { Failure } from '~/utils/outcome'

export type SkillImport = components['schemas']['SkillImport']
export type LeftOut = components['schemas']['SkillLeftOut']

/** The largest archive that the hub takes, in bytes. */
export const archiveLimit = 10_000_000

const reasons: Record<LeftOut['reason'], string> = {
  script: 'a script, and skills hold no programs',
  hook: 'a hook, and nothing of a package is run',
  local_server: 'an MCP server that is a program to run, not an address',
  unreadable_server: 'an MCP server that is not written as it has to be',
  unreadable_manifest: 'this list of MCP servers cannot be read',
  too_many_servers: 'the package names too many MCP servers',
  report_cut: 'there was more about MCP servers and hooks than this list holds',
  link: 'a link to another file',
  not_text: 'not a text file',
  bad_path: 'its name or place is not allowed in a skill',
  format: 'a skill may not hold this kind of file',
  empty: 'the file is empty',
  outside_skill: 'it belongs to no skill',
  unreadable_instructions: 'the instructions of this skill cannot be read',
  no_name: 'this skill has no valid name',
  same_name: 'another skill of the package has the same name',
  too_many_files: 'this skill has too many files',
  too_large: 'too large',
  draft_exists: 'this skill has a draft already, and an import overwrites nothing',
}

/** One line of what did not come in. Without a path it is about the package. */
export function leftOutText({ path, reason }: LeftOut): string {
  // A newer hub may know a reason that this page does not.
  return `${path || 'The package'}: ${reasons[reason] ?? String(reason).replaceAll('_', ' ')}.`
}

const refusals: Record<string, string> = {
  forbidden: 'You may read here but not write, so you cannot import here.',
  unknown_scope: 'There is no such place, or it is not for you.',
  commit_required:
    'Give the full commit: 40 or 64 characters, digits and lowercase a to f. A branch, a tag or a short commit is refused, because it can change.',
  invalid_url:
    'This is not the address of a repository. Write it like https://github.com/owner/repository, without the page of a branch or a file.',
  host_not_allowed: 'The operator has not allowed this host.',
  private_address: 'This host has an address inside a private network, so the hub does not ask it.',
  not_found_at_source:
    'There is no such repository or commit. A private repository looks the same: upload its archive instead.',
  source_refused: 'The host of the repository refused to give the archive.',
  source_unreachable: 'The host of the repository did not answer. Try again later.',
  too_large:
    'The archive is too large: up to 10 MB, and 30 MB unpacked. Upload only the directory that you need.',
  too_many_files: 'The archive has too many files: up to 2000.',
  unsupported_archive: 'This archive cannot be read. Use a ZIP or a tar.gz.',
  corrupt_archive: 'The archive is damaged.',
  invalid_archive: 'The archive did not arrive whole. Try again.',
  path_escape: 'A path in the package leads out of it, so all of it is refused',
  same_path: 'The package has the same file twice, so all of it is refused',
  unreadable_path: 'The package has a file name with hidden characters, or one that is too long.',
  too_many_skills: 'The package has too many skills: up to 50. Name one directory of it.',
  nothing_to_import: 'There is no skill in the package that can be imported.',
}

/** Why the hub imported nothing, in plain words. */
export function importProblem(failure: Omit<Failure, 'ok'>): string {
  // A request over the limit gets no reason, only this status.
  const code = failure.status === 413 ? 'too_large' : failure.code
  const text = refusals[code]
  if (!text) return problemText(failure)
  return failure.path ? `${text}: ${failure.path}` : text
}

/** Where a package came from. */
export function sourceText({ kind, url, path }: SkillImport['source']): string {
  const from = kind === 'git' ? url : 'An uploaded archive'
  return path ? `${from}, directory ${path}` : from
}

export function importCounts({ skills, left_out }: SkillImport): string {
  const drafts = skills.length === 1 ? '1 draft' : `${skills.length} drafts`
  return `${drafts}, ${left_out.length} left out`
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
