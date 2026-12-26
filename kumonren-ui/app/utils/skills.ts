/** The address of a skill in this application. */
export function skillPage(scope: string, name: string, rest = '') {
  return { path: `/skills/${encodeURIComponent(name)}${rest}`, query: { scope } }
}

/** The same pages for an agent, under their own address. */
export function agentPage(scope: string, name: string, rest = '') {
  return { path: `/agents/${encodeURIComponent(name)}${rest}`, query: { scope } }
}

/** The instructions that a new skill starts with. */
export function newInstructions(name: string): string {
  return `---\nname: ${name}\ndescription: What it is for.\n---\nWhat to do.\n`
}

export function stateWords(state: string): string {
  return state === 'in_review' ? 'in review' : state
}
