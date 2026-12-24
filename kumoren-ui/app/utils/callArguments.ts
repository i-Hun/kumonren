/**
 * The arguments of a call as names and texts, easier to read than JSON. `null`
 * when they have another shape. The card always has the exact text too: only
 * that is what the person allows.
 */
export function readArguments(json: string): [string, string][] | null {
  let value: unknown
  try {
    value = JSON.parse(json)
  } catch {
    return null
  }
  if (typeof value !== 'object' || value === null || Array.isArray(value)) return null
  const fields = Object.entries(value)
  if (fields.length === 0) return null
  return fields.map(([name, field]) => [
    name,
    typeof field === 'string' ? field : JSON.stringify(field, null, 2),
  ])
}
