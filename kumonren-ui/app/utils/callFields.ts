/**
 * One argument of a call: a string as its text, anything else as it was written.
 * A string is shown as written too where its text would hide what it is. The
 * label is the name, or its JSON form where the name alone would mislead.
 */
export interface Field {
  name: string
  label: string
  value: string
  written: boolean
}

const tokens = /"(?:\\.|[^"\\])*"|[{}[\]:,]|[^\s{}[\]:,"]+/g

/** JSON lets DEL and the C1 controls stand as they are, where nobody sees them. */
function visible(json: string): string {
  return json.replace(
    /[\u007f-\u009f]/g,
    (found) => `\\u${found.charCodeAt(0).toString(16).padStart(4, '0')}`,
  )
}

function label(name: string): string {
  const misleads = name !== name.trim() || name.startsWith('"') || /\p{Cc}/u.test(name)
  return misleads ? visible(JSON.stringify(name)) : name
}

function readsAsJson(text: string): boolean {
  try {
    JSON.parse(text)
    return true
  } catch {
    return false
  }
}

/** The text of a written string, or null where it has to be shown as written. */
function plain(written: string): string | null {
  if (!written.startsWith('"')) return null
  const text = JSON.parse(written) as string
  const hides = text === '' || /(?![\t\n])\p{Cc}/u.test(text) || readsAsJson(text)
  return hides ? null : text
}

/**
 * The arguments of a call as named fields, or null if the text is no JSON object
 * or names a field twice. Numbers and nested values are cut out of the text as
 * they are: parsing them could show another call than the one that is allowed.
 */
export function callFields(text: string): Field[] | null {
  try {
    const whole: unknown = JSON.parse(text)
    if (typeof whole !== 'object' || whole === null || Array.isArray(whole)) return null
  } catch {
    return null
  }
  const found = [...text.matchAll(tokens)]
  const fields: Field[] = []
  let depth = 0
  let start = 1
  for (const [index, token] of found.entries()) {
    if (token[0] === '{' || token[0] === '[') depth += 1
    else if (token[0] === '}' || token[0] === ']') depth -= 1
    const ends = depth === 0 || (depth === 1 && token[0] === ',')
    if (!ends) continue
    // A member is its name, a colon and its value.
    const [name, , first] = found.slice(start, index)
    start = index + 1
    if (!name || !first) continue
    const written = text.slice(first.index, found[index - 1]!.index + found[index - 1]![0].length)
    const decoded = plain(written)
    const key = JSON.parse(name[0]) as string
    fields.push({
      name: key,
      label: label(key),
      value: decoded ?? visible(written),
      written: decoded === null,
    })
  }
  const names = new Set(fields.map((field) => field.name))
  return fields.length > 0 && names.size === fields.length ? fields : null
}
