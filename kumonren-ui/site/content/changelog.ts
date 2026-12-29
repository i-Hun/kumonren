import { execFileSync } from 'node:child_process'

export interface Change {
  number: number
  title: string
}

export interface Version {
  /** Empty for what no version has yet. */
  tag: string
  date: string
  days: { date: string; changes: Change[] }[]
}

/** The merged pull requests by version and day, the newest first. */
export function readChangelog(root: string): Version[] {
  const git = (...words: string[]) =>
    execFileSync('git', words, { cwd: root, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 }).trim()
  if (git('rev-parse', '--is-shallow-repository') === 'true')
    throw new Error('the changelog needs the whole history: git fetch --unshallow --tags')

  const tags = git('tag', '--list', 'v*', '--merged', 'HEAD', '--sort=creatordate')
    .split('\n')
    .filter(Boolean)
  // The first version that has a commit is the one that brought it.
  const versionOf = new Map<string, string>()
  for (const tag of tags)
    for (const commit of git('rev-list', tag).split('\n'))
      if (!versionOf.has(commit)) versionOf.set(commit, tag)

  const dateOf = (commit: string) => git('log', '-1', '--format=%cs', commit)
  const versions = new Map<string, Map<string, Change[]>>(
    ['', ...tags.reverse()].map((tag) => [tag, new Map()]),
  )
  const records = (...words: string[]) =>
    git('log', ...words, '--format=%H%x1f%cs%x1f%s%x1f%b%x1e')
      .split('\x1e')
      .map((record) => record.trim().split('\x1f'))
  // GitHub names a squashed pull request at the end of the subject. Only on the line of
  // main itself: elsewhere the number may be that of an issue.
  const main = new Set(git('rev-list', '--first-parent', 'HEAD').split('\n'))
  const seen = new Set<number>()
  for (const [commit = '', date = '', subject = '', body = ''] of records()) {
    const merged = /^Merge pull request #(\d+) /.exec(subject)?.[1]
    const [, squashed, number] = /^(.+) \(#(\d+)\)$/.exec(main.has(commit) ? subject : '') ?? []
    const found = Number(merged ?? number)
    const title = merged ? body.trim().split('\n')[0] : squashed
    if (!found || !title || seen.has(found)) continue
    seen.add(found)
    const days = versions.get(versionOf.get(commit) ?? '')!
    days.set(date, [...(days.get(date) ?? []), { number: found, title }])
  }
  return [...versions]
    .map(([tag, days]) => ({
      tag,
      date: tag && dateOf(tag),
      days: [...days]
        .map(([date, changes]) => ({ date, changes }))
        .sort((one, other) => other.date.localeCompare(one.date)),
    }))
    .filter(({ days }) => days.length)
}
