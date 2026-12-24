/** What the hub said to a request. Status 0: no answer came, so nobody knows. */
export type Outcome<T> = { ok: true; data: T } | { ok: false; status: number; code: string }

interface Answered<T> {
  data?: T
  error?: unknown
  response: Response
}

export async function outcome<T>(request: Promise<Answered<T>>): Promise<Outcome<T>> {
  try {
    const { data, error, response } = await request
    if (response.ok) return { ok: true, data: data as T }
    return { ok: false, status: response.status, code: codeOf(error) }
  } catch {
    return { ok: false, status: 0, code: 'no_answer' }
  }
}

function codeOf(error: unknown): string {
  if (typeof error === 'object' && error !== null && 'error' in error) return String(error.error)
  return 'no_reason_given'
}

/** The outcome is unknown or the hub asks to come back: the same request may be sent again. */
export function mayRepeat(status: number): boolean {
  return status === 0 || status >= 500
}

const texts: Record<string, string> = {
  no_answer: 'No answer from the hub. It is not known if it got this. Try again.',
  try_again: 'The hub cannot do this right now. Try again.',
  internal: 'The hub failed. Try again, and tell your administrator if it happens again.',
  unauthorized: 'You are not signed in.',
  invalid_form_key: 'Your session has changed. Try again.',
  empty_text: 'Write a message first.',
  text_too_long: 'The message is too long.',
  null_character: 'The message has a character that cannot be stored.',
  idempotency_key_reused: 'The hub refused the repeat of this message. Send it again.',
  no_sandbox: 'This hub has no sandboxes. Files and the agents of teams need them.',
  file_too_large: 'A file may have up to 10 MB.',
  empty_file: 'The file is empty.',
  invalid_name: 'The file has no usable name.',
  no_room_for_files: 'Your files take 1 GB, and there is no room for more.',
  too_many_files: 'A message may have up to 10 files.',
  unknown_file: 'A file of this message is not there any more. Attach it again.',
  unknown_session: 'There is no such conversation.',
  not_an_approver: 'You are not among the people who may answer this question.',
  approval_expired: 'The time to answer is over.',
  approval_closed: 'This question already has an answer.',
  approval_stale: 'The question has changed. Read it again before you answer.',
}

export function problemText(failure: { status: number; code: string }): string {
  return texts[failure.code] ?? `The hub refused: ${failure.code} (${failure.status}).`
}
