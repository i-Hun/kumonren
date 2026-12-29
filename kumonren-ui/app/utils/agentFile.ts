/** The list that `AGENT.md` has at its top. */
export type AgentList = 'tools' | 'skills'

interface Found {
  /** The entries that the list has now. */
  entries: string[]
  /** The file with one more entry at the end of the list. */
  added: (value: string) => string
}

/** The instructions that a new agent starts with. */
export function newAgent(name: string): string {
  return `---\nname: ${name}\ndescription: What it does.\ntools: []\nskills: []\n---\nWhat to do.\n`
}

/** The names in a list at the top of the file, or null when they cannot be read. */
export function entriesOf(text: string, list: AgentList): string[] | null {
  return find(text, list)?.entries ?? null
}

/**
 * The file with `value` in the list, or null when the list is written in a form
 * that this does not change. The hub checks the result, as any text.
 */
export function addEntry(text: string, list: AgentList, value: string): string | null {
  const found = find(text, list)
  if (!found) return null
  return found.entries.includes(value) ? text : found.added(value)
}

const unquoted = (entry: string) => entry.trim().replace(/^(["'])(.*)\1$/, '$2')

function header(text: string) {
  const lines = text.split('\n')
  const end = lines.findIndex((line, index) => index > 0 && line.trimEnd() === '---')
  if (lines[0]?.trimEnd() !== '---' || end < 0) return null
  const replaced = (from: number, count: number, line: string) =>
    lines.toSpliced(from, count, line).join('\n')

  return { lines, end, replaced }
}

export const delegationModes = ['disabled', 'auto', 'prefer', 'orchestrator'] as const
export type DelegationMode = (typeof delegationModes)[number]

/** An absent mode means auto. Leave the file as it is until someone chooses a mode. */
export function delegationOf(text: string) {
  const top = header(text)
  if (!top) return null
  const { lines, end, replaced } = top
  // Only a block mapping can take a new top-level line.
  let first = 1
  while (first < end && /^\s*(?:#|$)/.test(lines[first]!)) first++
  if (first === end || !/^[\w-]+\s*:(?:\s|$)/.test(lines[first]!)) return null

  let at = end
  for (let index = first; index < end; index++) {
    const line = lines[index]!
    if (!/^\s*["']?delegation["']?\s*:/.test(line)) continue
    if (at !== end || !line.startsWith('delegation:')) return null
    if (/^\s+\S/.test(lines[index + 1]!)) return null
    at = index
  }
  const value = at === end ? 'auto' : unquoted(lines[at]!.slice('delegation:'.length))
  const mode = delegationModes.find((one) => one === value)
  if (!mode) return null
  return {
    mode,
    changed: (next: DelegationMode) => replaced(at, at === end ? 0 : 1, `delegation: ${next}`),
  }
}

/** Only the two forms that people write: `[a, b]`, and one `- a` on each line. */
function find(text: string, list: AgentList): Found | null {
  const top = header(text)
  if (!top) return null
  const { lines, end, replaced } = top
  const at = lines.findIndex((line, index) => index < end && line.startsWith(`${list}:`))
  if (at < 0) return { entries: [], added: (value) => replaced(end, 0, `${list}: [${value}]`) }
  const rest = lines[at]!.slice(list.length + 1).trim()

  const flow = /^\[([^[\]{}#]*)\]$/.exec(rest)
  if (flow) {
    const entries = flow[1]!.split(',').map(unquoted).filter(Boolean)
    const before = flow[1]!.trim().replace(/,$/, '')
    return {
      entries,
      added: (value) => replaced(at, 1, `${list}: [${before ? `${before}, ` : ''}${value}]`),
    }
  }
  if (rest !== '') return null

  let after = at + 1
  const entries: string[] = []
  let indent = '  '
  for (; after < end; after++) {
    const item = /^(\s*)- +([^#]+)$/.exec(lines[after]!.trimEnd())
    if (!item) break
    indent = item[1]!
    entries.push(unquoted(item[2]!))
  }
  // Something else stands under the field.
  if (after < end && /^\s/.test(lines[after]!)) return null
  if (!entries.length) {
    return { entries, added: (value) => replaced(at, 1, `${list}: [${value}]`) }
  }
  return { entries, added: (value) => replaced(after, 0, `${indent}- ${value}`) }
}
