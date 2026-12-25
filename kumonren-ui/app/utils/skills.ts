/** The address of a skill in this application. */
export function skillPage(scope: string, name: string, rest = '') {
  return { path: `/skills/${encodeURIComponent(name)}${rest}`, query: { scope } }
}

/** The instructions that a new skill starts with. */
export function newInstructions(name: string): string {
  return `---\nname: ${name}\ndescription: What it is for.\n---\nWhat to do.\n`
}

/** A new id of a proposal. A repeat with the same id sends nothing twice.
 * `crypto.randomUUID` is missing on a hub that is not served over HTTPS. */
export function newId(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(16))
  return Array.from(bytes, (byte) => byte.toString(16).padStart(2, '0')).join('')
}

export function stateWords(state: string): string {
  return state === 'in_review' ? 'in review' : state
}
