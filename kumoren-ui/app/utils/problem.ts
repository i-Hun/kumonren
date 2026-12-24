const messages: Record<string, string> = {
  unauthorized: 'Sign in on the current pages, in another tab, then try again.',
  unreachable: 'The hub could not be reached. Try again.',
  forbidden: 'You may not do this in that scope.',
  invalid_form_key: 'The session changed. Reload the page.',
  unknown_skill: 'There is no such skill, or it is not for you.',
  unknown_proposal: 'There is no such proposal, or it is not for you.',
  never_checked: 'The version in use never passed the check, so nobody may use it.',
  draft_exists: 'There is already a draft.',
  version_not_next: 'This is not the number of the next version.',
  review_busy: 'Another version is in review.',
  wrong_state: 'The version is not in the state for this step.',
  text_changed: 'The draft changed meanwhile. Copy your text, then reload the page.',
  label_moved: 'Somebody changed the version in use. Reload and look again.',
  access_changed: 'Somebody changed the access. Reload and look again.',
  id_reused: 'An earlier try with other words arrived. Send again to propose these too.',
  already_decided: 'Somebody decided about it before.',
  check_failed: 'The text did not pass the check.',
  unknown_key: 'There is no such key any more.',
  unknown_team: 'There is no such team, or you are not in it.',
  unknown_agent: 'There is no such agent, or it is not for you.',
  too_many_keys: 'You have 50 keys that work. Revoke one first.',
  invalid_name: 'The name is one line of up to 100 characters.',
  invalid_days: 'A key works from 1 to 366 days.',
  invalid_limit: 'This limit is too small or too big.',
  try_again: 'The hub is busy. Try again.',
  unknown_task: 'There is no such task on this board.',
  not_allowed: 'The task does not allow this as it is now.',
  stale_claim: 'Somebody else moved the task on meanwhile.',
  cycle: 'A task cannot wait for itself, also not through other tasks.',
  no_sandbox: 'This hub has no sandbox, so the agent cannot run here.',
  task_conversation_used:
    'You wrote into the conversation of this attempt before. Start again for a new one.',
  idempotency_key_reused: 'An earlier try with other words arrived.',
  turn_refused: 'The turn of the agent was refused.',
  not_assignee: 'The task is not yours.',
}

/** What to tell the person about an answer that is not a success. */
export function problemText(error: unknown, status: number): string {
  const body = (typeof error === 'object' && error !== null ? error : {}) as {
    error?: string
    field?: string
  }
  if (body.error === 'invalid' && body.field) return `The field "${body.field}" is not valid.`
  const known = body.error && messages[body.error]
  if (known) return known
  const field = body.error?.match(/^invalid_(\w+)$/)?.[1]
  if (field) return `The field "${field}" is not valid.`
  return `The hub refused the request (${status}).`
}

/** The findings of the check, if the answer holds some. */
export function findingsOf(error: unknown): { file: string; code: string; detail: string }[] {
  const body = (typeof error === 'object' && error !== null ? error : {}) as {
    findings?: { file: string; code: string; detail: string }[]
  }
  return body.findings ?? []
}

/** A request that never reached the hub is answered like a refusal, so every
 * caller hears of it and no button stays busy. */
export function unreachable(): Response {
  return new Response(JSON.stringify({ error: 'unreachable' }), {
    status: 503,
    headers: { 'content-type': 'application/json' },
  })
}
