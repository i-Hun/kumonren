export interface Source {
  report: string
  pointer: string
  value: number
}

export interface Change {
  store: string
  field: string
  kind: string
  sources: Source[]
}

export interface Total {
  name: string
  before: number
  after: number
  difference: number
}

/** An answer of the personal agent is a text, one of the comparison has rows. */
export type Answer =
  | { kind: 'text'; text: string }
  | { kind: 'comparison'; totals: Total[]; changes: Change[]; raw: string }
  | { kind: 'other'; raw: string }

type Fields = Record<string, unknown>

/** `other` keeps the whole answer visible when it has a shape we do not know. */
export function readAnswer(raw: string): Answer {
  const answer = fieldsOf(parse(raw))
  if (!answer) return { kind: 'other', raw }
  if (typeof answer.text === 'string' && Object.keys(answer).length === 1) {
    return { kind: 'text', text: answer.text }
  }
  const changes = every(answer.deltas, readChange)
  const totals = every(answer.aggregates, readTotal)
  if (!changes || !totals) return { kind: 'other', raw }
  return {
    kind: 'comparison',
    totals,
    changes,
    raw,
  }
}

function parse(text: string): unknown {
  try {
    return JSON.parse(text)
  } catch {
    return null
  }
}

function fieldsOf(value: unknown): Fields | null {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
    ? (value as Fields)
    : null
}

/** All of the list, or nothing: a row that cannot be read is never left out silently. */
function every<T>(value: unknown, read: (fields: Fields) => T | null): T[] | null {
  if (!Array.isArray(value)) return null
  const rows: T[] = []
  for (const item of value) {
    const fields = fieldsOf(item)
    const row = fields && read(fields)
    if (!row) return null
    rows.push(row)
  }
  return rows
}

function readChange({ store, field, kind, citations }: Fields): Change | null {
  const sources = every(citations, readSource)
  if (typeof store !== 'string' || typeof field !== 'string') return null
  if (typeof kind !== 'string' || !sources) return null
  return { store, field, kind, sources }
}

function readSource({ report, pointer, value }: Fields): Source | null {
  if (typeof report !== 'string' || typeof pointer !== 'string') return null
  return typeof value === 'number' ? { report, pointer, value } : null
}

function readTotal({ name, value_a: before, value_b: after, value }: Fields): Total | null {
  if (typeof name !== 'string' || typeof before !== 'number') return null
  if (typeof after !== 'number' || typeof value !== 'number') return null
  return { name, before, after, difference: value }
}

/** As much as the hub reads at once. */
const spokenLimit = 4096

/** What is read aloud of an answer, with the notes of the hub before it. */
export function spokenText(raw: string, notes = ''): string {
  const shown = readAnswer(raw)
  if (shown.kind !== 'text') return ''
  const spoken = notes ? `${notes}\n\n${shown.text}` : shown.text
  // The server counts code points.
  return Array.from(spoken).slice(0, spokenLimit).join('')
}
