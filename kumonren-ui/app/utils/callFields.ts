/** One argument of a call: a string as its text, anything else as it was written. */
export interface Field {
  name: string
  value: string
  written: boolean
}

const tokens = /"(?:\\.|[^"\\])*"|[{}[\]:,]|[^\s{}[\]:,"]+/g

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
    const isText = written.startsWith('"') && written !== '""'
    fields.push({
      name: JSON.parse(name[0]) as string,
      value: isText ? (JSON.parse(written) as string) : written,
      written: !isText,
    })
  }
  const names = new Set(fields.map((field) => field.name))
  return fields.length > 0 && names.size === fields.length ? fields : null
}
