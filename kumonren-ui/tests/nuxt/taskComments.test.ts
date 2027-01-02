import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import TaskPage from '~/pages/teams/[team]/board/[task].vue'
import BoardPage from '~/pages/teams/[team]/board/index.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, refused } from '../hubStandIn'

const board = '/api/v1/teams/ops/board'
const one = `${board}/t1`
const thread = `${one}/comments`
const done = json({ replayed: false })
const task = {
  id: 't1',
  title: 'Write the report',
  status: 'ready',
  assignee: 'p1',
  assignment: 1,
  revision: 0,
  waits_for: [],
  block: null,
  comment_count: 0,
  review_required: false,
}

const comment = {
  id: 'c1',
  author: 'p2',
  kind: 'person',
  text: 'First line\n<img src="x" onerror="alert(1)">',
  created_at: '2026-12-25T18:41:23Z',
  edited: false,
  read: false,
  can_edit: false,
  can_answer: false,
}

function shown(comments: object[], fields: object = {}, extra: object = {}) {
  return json({
    task: { ...task, body: 'For Friday.', comment_count: comments.length, ...fields },
    comments,
    can_edit: true,
    attempts: [],
    run: null,
    plan: { mode: 'classic', start_at: null, start_note: null },
    cycles: [],
    cost_micro: 0,
    ...extra,
  })
}

let page: VueWrapper

afterEach(() => {
  page?.unmount()
  vi.useRealTimers()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

async function open(routes: Parameters<typeof hubStandIn>[0], list = false) {
  vi.spyOn(document, 'visibilityState', 'get').mockReturnValue('visible')
  const hub = hubStandIn({
    [`GET ${board}`]: [json({ tasks: [] })],
    'GET /api/v1/teams/ops/people': [json({ people: [{ id: 'p2', name: 'Bob', current: true }] })],
    [`GET ${board}/model`]: [json({ model: null, models: ['Swift'], can_edit: true })],
    ...routes,
  })
  useSessionStore().$patch({ status: 'in', person: { id: 'p1', name: 'Ann' }, formKey: 'key-1' })
  // Use real timers for routing, and a test clock from the first response on.
  const ready = Promise.withResolvers<undefined>()
  vi.stubGlobal('fetch', (request: Request) => ready.promise.then(() => hub.fetch(request)))
  page = list
    ? await mountSuspended(BoardPage, { route: '/teams/ops/board?view=table' })
    : await mountSuspended(TaskPage, { route: '/teams/ops/board/t1' })
  vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
  ready.resolve(undefined)
  await flushPromises()
  return hub
}

const field = (label: string) => page.get<HTMLTextAreaElement>(`[aria-label="${label}"]`)

async function click(label: string) {
  const button = page.findAll('button').find((one) => one.text() === label)
  expect(button, label).toBeDefined()
  await button!.trigger('click')
  await flushPromises()
}

async function submit(label: string) {
  await page
    .findAll('form')
    .find((form) => form.text().includes(label))!
    .trigger('submit')
  await flushPromises()
}

it('updates comment counts per row even when no task runs, without clearing a new task', async () => {
  const list = (count: number) =>
    json({
      tasks: [
        { ...task, comment_count: count },
        { ...task, id: 't2', title: 'Print it' },
      ],
    })
  await open({ [`GET ${board}`]: [list(1), list(2)] }, true)
  const row = (title: string) => page.findAll('tr').find((row) => row.text().includes(title))!
  expect(row(task.title).text()).toContain('1 comment')
  expect(row('Print it').text()).toContain('0 comments')
  const title = page.get<HTMLInputElement>('input[aria-label="Title"]')
  await title.setValue('Next task')
  await vi.advanceTimersByTimeAsync(3000)
  expect(row(task.title).text()).toContain('2 comments')
  expect(title.element.value).toBe('Next task')
})

it('shows attributed plain text, edits, read status and replies on an idle task', async () => {
  const edited = { ...comment, read: true, edited: true, text: 'Revised.' }
  const reply = { ...comment, id: 'c2', kind: 'agent', author: 'agent', text: 'I will check.' }
  await open({ [`GET ${one}`]: [shown([comment]), shown([edited, reply])] })
  expect(page.text()).toContain(comment.text)
  expect(page.find('img').exists()).toBe(false)
  expect(page.text()).toContain('Bob')
  expect(page.get('time').attributes('datetime')).toBe(comment.created_at)
  expect(page.get('time').text()).toContain('2026')
  expect(page.text()).toContain('Not read by the agent')
  await vi.advanceTimersByTimeAsync(3000)
  expect(page.text()).not.toContain(comment.text)
  expect(page.text()).toContain(edited.text)
  expect(page.text()).toContain('Edited')
  expect(page.text()).toContain('Read by the agent')
  expect(page.text()).toContain('Agent')
  expect(page.text()).toContain(reply.text)
  expect(page.text()).not.toContain('Not read by the agent')
})

it('keeps the draft and key after a failed add and clears it only on confirmation', async () => {
  const hub = await open({
    [`GET ${one}`]: [shown([]), shown([]), shown([{ ...comment, author: 'p1' }])],
    [`POST ${thread}`]: [refused('try_again', 503), done],
  })
  expect(page.text()).toContain('Add comment')
  const draft = field('Comment')
  await draft.setValue('   ')
  await submit('Add comment')
  expect(hub.to('POST', thread)).toHaveLength(0)
  await draft.setValue(comment.text)
  await submit('Add comment')
  expect(page.text()).toContain('The hub cannot do this right now')
  expect(draft.element.value).toBe(comment.text)
  await submit('Add comment')
  const [first, retry] = hub.to('POST', thread)
  expect(first!.body).toEqual({ action: 'add', text: comment.text })
  expect(first!.headers.get('x-form-key')).toBe('key-1')
  const key = first!.headers.get('idempotency-key')
  expect(key).toBeTruthy()
  expect(retry!.headers.get('idempotency-key')).toBe(key)
  expect(field('Comment').element.value).toBe('')
  expect(page.text()).toContain(comment.text)
})

it('a slow poll cannot undo an add and its response does not erase the next draft', async () => {
  const poll = Promise.withResolvers<Response>()
  const post = Promise.withResolvers<Response>()
  const hub = await open({
    [`GET ${one}`]: [shown([]), () => poll.promise, shown([comment])],
    [`POST ${thread}`]: [() => post.promise],
  })
  await vi.advanceTimersByTimeAsync(3000)
  expect(hub.to('GET', one)).toHaveLength(2)
  await field('Comment').setValue(comment.text)
  await submit('Add comment')
  await field('Comment').setValue('My next thought')
  await submit('Add comment')
  expect(hub.to('POST', thread)).toHaveLength(1)
  post.resolve(done())
  await flushPromises()
  poll.resolve(shown([])())
  await flushPromises()
  expect(page.text()).toContain(comment.text)
  expect(field('Comment').element.value).toBe('My next thought')
})

it('lets the author edit and confirm deletion of just their comment, keeping other drafts', async () => {
  const own = { ...comment, author: 'p1', id: 'mine', can_edit: true, text: 'Draft one.' }
  const edited = { ...own, edited: true, text: 'Make that two.' }
  const hub = await open({
    [`GET ${one}`]: [
      shown([own]),
      shown([own, comment]),
      shown([edited, comment]),
      shown([comment]),
    ],
    [`POST ${thread}`]: [done],
  })
  await field('Comment').setValue('An unrelated thought')
  await click('Edit comment')
  expect(field('Edit comment').element.value).toBe(own.text)
  await field('Edit comment').setValue(edited.text)
  await vi.advanceTimersByTimeAsync(3000)
  expect(page.text()).toContain(comment.text)
  expect(field('Edit comment').element.value).toBe(edited.text)
  await submit('Save comment')
  expect(page.text()).toContain(edited.text)
  await click('Delete comment')
  expect(hub.to('POST', thread).map(({ body }) => body)).toEqual([
    { action: 'edit', id: own.id, text: edited.text },
  ])
  await click('Delete for good')
  expect(hub.to('POST', thread)[1]!.body).toEqual({ action: 'delete', id: own.id })
  expect(page.text()).not.toContain(edited.text)
  expect(page.text()).toContain(comment.text)
  expect(page.text()).not.toContain('Edit comment')
  expect(page.text()).not.toContain('Delete comment')
  expect(field('Comment').element.value).toBe('An unrelated thought')
})

const question = {
  ...comment,
  id: 'q1',
  kind: 'question',
  author: 'agent',
  text: 'Which month?',
  can_answer: true,
}
const waiting = { status: 'running', assignee: 'agent', asks: 'question' }
const run = { conversation: 'only-for-starter', state: 'waiting', started_by: 'p1' }

it('answers the question in one action, separately from the comment draft', async () => {
  const answer = { ...comment, id: 'a1', kind: 'answer', author: 'p1', text: 'May' }
  const hub = await open({
    [`GET ${one}`]: [
      shown([question], waiting, { run, can_edit: false }),
      shown(
        [{ ...question, can_answer: false }, answer],
        { status: 'running' },
        { can_edit: false },
      ),
    ],
    [`POST ${thread}`]: [done],
  })
  expect(page.text()).toContain('Which month?')
  expect(page.text()).not.toContain('waits for an approval')
  await field('Comment').setValue('Separate comment')
  await field('Answer').setValue('May')
  await submit('Answer and continue')
  expect(hub.to('POST', thread).map(({ body }) => body)).toEqual([
    { action: 'answer', id: 'q1', text: 'May' },
  ])
  expect(page.text()).toContain('May')
  expect(page.text()).not.toContain('Answer and continue')
  expect(field('Comment').element.value).toBe('Separate comment')
})

it('shows a question to another member without inviting an answer or a private approval', async () => {
  await open({
    [`GET ${one}`]: [
      shown([{ ...question, can_answer: false }], waiting, {
        run: { ...run, started_by: 'p2' },
        can_edit: false,
      }),
    ],
  })
  expect(page.text()).toContain('Question')
  expect(page.text()).toContain(question.text)
  expect(page.text()).not.toContain('Answer and continue')
  expect(page.find('a[href*="only-for-starter"]').exists()).toBe(false)
})

it('preserves words for copying when a question expires before the answer arrives', async () => {
  await open({
    [`GET ${one}`]: [
      shown([question], waiting, { run, can_edit: false }),
      shown([{ ...question, can_answer: false }], { status: 'running' }, { can_edit: false }),
    ],
    [`POST ${thread}`]: [refused('question_expired', 409)],
  })
  await field('Answer').setValue('December')
  await submit('Answer and continue')
  expect(page.text()).toContain('The time to answer is over')
  expect(page.text()).not.toContain('Answer and continue')
  expect(field('Answer').element.value).toBe('December')
})

it('saves a separate task draft, preserving the evidence requirement, even on retry', async () => {
  const initial = { body: '[evidence-required]\r\nSend a PDF.' }
  const edit = { title: 'May report', body: '[evidence-required]\nSend a CSV.' }
  const hub = await open({
    [`GET ${one}`]: [shown([], initial), shown([], initial), shown([], edit)],
    [`POST ${one}/edit`]: [refused('try_again', 503), done],
  })
  await field('Comment').setValue('Notes')
  await click('Edit task')
  expect(field('Title').element.value).toBe(task.title)
  expect(field('Body').element.value).toBe('Send a PDF.')
  await field('Title').setValue(edit.title)
  await field('Body').setValue('Send a CSV.')
  await submit('Save task')
  expect(page.text()).toContain('The hub cannot do this right now')
  expect(field('Body').element.value).toBe('Send a CSV.')
  await submit('Save task')
  const [first, retry] = hub.to('POST', `${one}/edit`)
  expect(first!.body).toEqual(edit)
  const key = first!.headers.get('idempotency-key')
  expect(key).toBeTruthy()
  expect(retry!.headers.get('idempotency-key')).toBe(key)
  expect(first!.headers.get('x-form-key')).toBe('key-1')
  expect(page.get('h1').text()).toBe(edit.title)
  expect(page.text()).toContain('Send a CSV.')
  expect(page.text()).toContain('Evidence required')
  expect(page.text()).not.toContain('[evidence-required]')
  expect(field('Comment').element.value).toBe('Notes')
})

it('keeps a task draft for copying when another member starts it, even after release', async () => {
  const hub = await open({
    [`GET ${one}`]: [
      shown([]),
      shown([comment]),
      shown([comment], { status: 'running' }, { can_edit: false }),
      shown([comment], { status: 'ready' }, { can_edit: false }),
    ],
  })
  await click('Edit task')
  await field('Body').setValue('Not yet saved')
  await vi.advanceTimersByTimeAsync(3000)
  expect(field('Body').element.value).toBe('Not yet saved')
  expect(page.text()).toContain('Save task')
  await vi.advanceTimersByTimeAsync(3000)
  expect(page.text()).not.toContain('Save task')
  expect(field('Body').element.value).toBe('Not yet saved')
  await click('Cancel edit')
  await vi.advanceTimersByTimeAsync(3000)
  expect(page.text()).toContain('ready')
  expect(page.text()).not.toContain('Edit task')
  expect(hub.to('POST', `${one}/edit`)).toHaveLength(0)
})

it('explains a rejected comment without replacing its draft', async () => {
  await open({
    [`GET ${one}`]: [shown([])],
    [`POST ${thread}`]: [refused('invalid_text', 422)],
  })
  const text = 'a'.repeat(4001)
  await field('Comment').setValue(text)
  await submit('Add comment')
  expect(page.get('[role="alert"]').text()).toContain('4000 characters')
  expect(field('Comment').element.value).toBe(text)
})

it.each(['done', 'cancelled'])('keeps the discussion live on a %s task', async (status) => {
  const closed = { can_edit: false }
  await open({
    [`GET ${one}`]: [shown([], { status }, closed), shown([comment], { status }, closed)],
  })
  await field('Comment').setValue('My draft')
  await vi.advanceTimersByTimeAsync(3000)
  expect(page.text()).toContain(comment.text)
  expect(field('Comment').element.value).toBe('My draft')
})

it('drops a revoked thread when returning to the tab, despite an older poll', async () => {
  const poll = Promise.withResolvers<Response>()
  const hub = await open({
    [`GET ${one}`]: [shown([comment]), () => poll.promise, refused('unknown_task', 404)],
  })
  await vi.advanceTimersByTimeAsync(3000)
  expect(hub.to('GET', one)).toHaveLength(2)
  const visibility = vi.spyOn(document, 'visibilityState', 'get')
  visibility.mockReturnValue('hidden')
  document.dispatchEvent(new Event('visibilitychange'))
  await vi.advanceTimersByTimeAsync(30_000)
  expect(hub.to('GET', one)).toHaveLength(2)
  visibility.mockReturnValue('visible')
  document.dispatchEvent(new Event('visibilitychange'))
  await flushPromises()
  poll.resolve(shown([comment])())
  await vi.advanceTimersByTimeAsync(30_000)
  expect(page.text()).toContain('There is no such page')
  expect(page.text()).not.toContain(comment.text)
  expect(hub.to('GET', one)).toHaveLength(3)
})

it('stops reading at sign-in and lets the same person resume their draft', async () => {
  const hub = await open({
    [`GET ${one}`]: [shown([]), shown([comment])],
    [`POST ${thread}`]: [refused('unauthorized', 401)],
    'GET /api/v1/sign-in': [json({ kind: 'token' })],
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-2' })],
  })
  await field('Comment').setValue('My draft')
  await submit('Add comment')
  await vi.advanceTimersByTimeAsync(30_000)
  expect(hub.to('GET', one)).toHaveLength(1)
  await useSessionStore().load()
  await flushPromises()
  expect(page.text()).toContain(comment.text)
  expect(field('Comment').element.value).toBe('My draft')
})
