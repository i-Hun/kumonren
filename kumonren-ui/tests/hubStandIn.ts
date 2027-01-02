import type { ListedConversation, Step, Turn, TurnEvent } from '../app/types/chat'

/** What was asked of the hub, as the tests compare it. */
export interface Asked {
  method: string
  path: string
  query: Record<string, string>
  headers: Headers
  body: unknown
}

type Reply = Response | Promise<Response>

/**
 * A hub of the test. `routes` maps `METHOD /path` to the answers in turn; the
 * last one repeats. A route that is not there fails the test.
 */
export function hubStandIn(routes: Record<string, ((asked: Asked) => Reply)[]>) {
  const asked: Asked[] = []
  const fetch = async (input: string | URL | Request, init?: RequestInit): Promise<Response> => {
    const request = input instanceof Request ? input : null
    const url = new URL(request?.url ?? String(input), 'http://hub.test')
    const path = url.pathname
    const method = request?.method ?? init?.method ?? 'GET'
    const isJson = request?.headers.get('content-type')?.includes('json') ?? false
    const text = request ? await request.text() : ''
    const one: Asked = {
      method,
      path,
      query: Object.fromEntries(url.searchParams),
      headers: request?.headers ?? new Headers(init?.headers),
      body: text === '' ? null : isJson ? JSON.parse(text) : text,
    }
    const answers = routes[`${method} ${path}`]
    // Every reading of a conversation asks for its files too.
    if (!answers && method === 'GET' && path.endsWith('/files')) return json({ files: [] })()
    // A turn that goes on or has failed asks for its steps.
    if (!answers && method === 'GET' && /\/turns\/[^/]+\/steps$/.test(path)) return stepsPage([])()
    // The form of a new card asks who can check the result.
    if (!answers && method === 'GET' && path.endsWith('/board/checks')) return json(checks)()
    // A board asks for the names of its team.
    if (!answers && method === 'GET' && /\/teams\/[^/]+\/people$/.test(path))
      return json({ people: [] })()
    // A new conversation has no configured model unless the test chooses one.
    if (!answers && method === 'GET' && path.endsWith('/model-purposes'))
      return json({ can_edit: false, models: [], purposes: [], operations: [] })()
    // Most installations have no setup in the web UI and check no releases.
    if (!answers && method === 'GET' && /\/(setup|version)$/.test(path))
      return refused('not_available', 404)()
    // Every personal conversation asks for its mode: as in the settings.
    if (!answers && method === 'GET' && /\/sessions\/[^/]+\/autonomy$/.test(path))
      return json({ mode: null, choices: ['limited', 'full', 'yolo', 'ask'] })()
    if (!answers && method === 'GET' && path.endsWith('/autonomy'))
      return json({
        mode: 'full',
        changes: 0,
        hasModeResetOverrides: false,
        aspects: [],
        tools: [],
      })()
    // Every personal conversation asks for the machines of the person: none.
    if (!answers && method === 'GET' && path.endsWith('/machines')) return json({ machines: [] })()
    asked.push(one)
    if (!answers) throw new Error(`no answer for ${method} ${path}`)
    const answer = answers.length > 1 ? answers.shift()! : answers[0]!
    return answer(one)
  }
  const to = (method: string, path: string) =>
    asked.filter((one) => one.method === method && one.path === path)
  return { fetch, asked, to }
}

/** What an installation with full autonomy offers a team. */
export const checks = {
  default: 'nobody',
  person_accepts: false,
  agents: ['company/reviewer', 'company/verifier'],
  options: ['nobody', 'automatic', 'agent', 'person'].map((by) => ({
    by,
    reason: null as string | null,
  })),
}

export function json(body: unknown, status = 200): () => Response {
  return () =>
    new Response(JSON.stringify(body), {
      status,
      headers: { 'content-type': 'application/json' },
    })
}

export const refused = (error: string, status: number) => json({ error }, status)

export function noAnswer(): Response {
  throw new TypeError('network')
}

export function event(
  sequence: number,
  kind = 'usage.sent',
  fields: { text?: string; facts?: Record<string, unknown> } = {},
) {
  return {
    sequence,
    turn_id: 't1',
    kind,
    facts: {},
    created_at: '2026-12-24T08:00:00Z',
    ...fields,
  } as TurnEvent
}

export function part(sequence: number, text: string, request = 't1/model-1') {
  return event(sequence, 'reply.text', { text, facts: { request_id: request, text_part: 1 } })
}

function frame(one: TurnEvent): string {
  return `id: ${one.sequence}\ndata: ${JSON.stringify(one)}\n\n`
}

/** A stream that ends after these events. */
export function streamOf(...events: TurnEvent[]): () => Response {
  return () =>
    new Response(events.map(frame).join(''), { headers: { 'content-type': 'text/event-stream' } })
}

/** A stream that stays open: the test writes to it. */
export function openStream() {
  let out: ReadableStreamDefaultController<Uint8Array>
  const body = new ReadableStream<Uint8Array>({ start: (controller) => void (out = controller) })
  const write = (text: string) => out.enqueue(new TextEncoder().encode(text))
  return {
    answer: () => new Response(body, { headers: { 'content-type': 'text/event-stream' } }),
    send: (one: TurnEvent) => write(frame(one)),
    write,
    end: () => out.close(),
    fail: () => out.error(new Error('broken')),
  }
}

export const ended = () => new Response(null, { status: 204 })

/** One conversation of the list; its title is its name unless a test says more. */
export function listed(name: string, fields: Partial<ListedConversation> = {}) {
  return {
    name,
    team: null,
    title: name,
    channel: null,
    last_message_at: '2026-12-24T08:00:00Z',
    agent: null,
    state: 'idle',
    step: null,
    cost: { settled_micro: 0, held_micro: 0 },
    unread: false,
    ...fields,
  } as ListedConversation
}

/** One page of the list. */
export const page = (
  sessions: ListedConversation[],
  next: string | null = null,
  active: ListedConversation[] = [],
) => json({ sessions, active, next_cursor: next })

const cost = { settled_micro: 0, held_micro: 0 }

export function turn(fields: Partial<Turn> = {}): Turn {
  const work = { agent: null, models: [], spare_models: [], step_count: 0, suggestions: [] }
  return { turn_id: 't1', cost, ...work, state: 'running', ...fields } as Turn
}

type Unnumbered<Kind> = Kind extends Step ? Omit<Kind, 'number'> : never

/** The steps of a turn from its first one. */
export const numbered = (...steps: Unnumbered<Step>[]) =>
  steps.map((step, index) => ({ ...step, number: index + 1 })) as Step[]

/** What the hub answers about the steps of a turn. */
export const stepsPage = (steps: Step[], next = '0.0.0', more = false) =>
  json({ steps, next, more })

export function conversation(...turns: (Turn | null)[]) {
  return {
    session_id: 'one',
    channel: null,
    agent: null,
    model: turns.length > 0 ? 'm-1' : null,
    cost: { settled_micro: 2100, held_micro: 0 },
    messages: turns.map((turn, index) => ({
      sequence: index + 1,
      text: `Message ${index + 1}`,
      correction_read: turn ? null : false,
      waiting: !turn,
      cancelled: false,
      undone: false,
      turn,
    })),
  }
}

export const done = (text: string, fields: Partial<Turn> = {}) =>
  turn({ state: 'done', answer: JSON.stringify({ text }), private_draft: '', ...fields })
