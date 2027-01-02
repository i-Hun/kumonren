import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import BulkActions from '~/components/BulkActions.vue'
import TaskPage from '~/pages/teams/[team]/board/[task].vue'
import BoardPage from '~/pages/teams/[team]/board/index.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, refused } from '../hubStandIn'

const bob = '28645525b3a1d8d8c243493780735384'
const cleo = 'b3f2ac1cfa578b34e7a8be60de14d09c'
const gone = '05d2abc4325a6fcdec54fe16b06d77fb'
const ids = [bob, cleo, gone]

const names = '/api/v1/teams/ops/people'
const board = '/api/v1/teams/ops/board'
const team = [
  { id: 'p1', name: 'Ann', current: true },
  { id: bob, name: 'Bob', current: true },
  { id: cleo, name: 'Cleo', current: false },
]
const left = json({
  people: team.map((one) => (one.id === bob ? { ...one, current: false } : one)),
})
const task = {
  id: 't1',
  title: 'Write the report',
  body: 'By Friday.',
  status: 'ready',
  assignee: null as string | null,
  assignment: 3,
  revision: 2,
  model: 'Swift',
  model_source: 'card',
  priority: 'normal',
  waits_for: [],
  block: null,
  waits_for_person: false,
  comment_count: 0,
  review_required: false,
  asks: null,
}
const plan = {
  mode: 'classic',
  criterion: null,
  check_command: null,
  max_cycles: null,
  budget_micro: null,
  deadline: null,
  start_at: null,
  start_note: null,
}
const card = (assignee: string | null, more = {}) =>
  json({
    task: { ...task, assignee },
    comments: [],
    can_edit: false,
    attempts: [],
    run: null,
    plan,
    cycles: [],
    cost_micro: 0,
    stop_reason: null,
    history: [],
    ...more,
  })
const comment = (id: string, author: string) => ({
  id,
  author,
  kind: 'person',
  text: `Comment ${id}`,
  created_at: '2026-12-24T08:00:00Z',
  edited: false,
  read: false,
  can_edit: false,
  can_answer: false,
})

let page: VueWrapper | undefined
afterEach(() => {
  page?.unmount()
  page = undefined
  vi.unstubAllGlobals()
})

async function open(
  at: string,
  routes: Parameters<typeof hubStandIn>[0] = {},
  cards: { id: string; assignee: string | null }[] = [],
) {
  const standIn = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1' })],
    [`GET ${names}`]: [json({ people: team })],
    [`GET ${board}/model`]: [json({ model: null, models: ['Swift'], can_edit: true })],
    [`GET ${board}`]: [json({ tasks: cards.map((one) => ({ ...task, ...one })) })],
    ...routes,
  })
  vi.stubGlobal('fetch', standIn.fetch)
  await useSessionStore().load()
  const Page = at.includes('/') ? TaskPage : BoardPage
  page = await mountSuspended(Page, { route: `/teams/ops/${at}` })
  await vi.waitFor(() =>
    expect(page!.find('[role="radio"], [data-id], [data-card]').exists()).toBe(true),
  )
  await flushPromises()
  return standIn
}

const radio = (label: string) => page!.findAll('label').find((one) => one.text() === label)
const choice = () => page!.getComponent({ name: 'USelectMenu' })
async function chooseColleague(id: string) {
  await page!.get('[role="radio"][value="colleague"]').trigger('click')
  expect(choice().props('items')).toEqual([{ value: bob, label: 'Bob' }])
  choice().vm.$emit('update:modelValue', id)
  await flushPromises()
}
const formWith = (text: string) => page!.findAll('form').find((one) => one.text().includes(text))!

describe('a card for a colleague', () => {
  it('is created for the person who was chosen', async () => {
    const standIn = await open('board?view=table', {
      [`POST ${board}`]: [json({ task: { ...task, assignee: bob }, replayed: false })],
    })
    await page!.get('input[aria-label="Title"]').setValue('Write the report')
    await page!.get('[role="radio"][value="colleague"]').trigger('click')
    // Nobody is chosen yet, so there is nothing to send.
    expect(formWith('Add task').get('[type="submit"]').attributes('disabled')).toBeDefined()

    await chooseColleague(bob)
    await formWith('Add task').trigger('submit')
    await flushPromises()

    expect(standIn.to('POST', board)[0]!.body).toMatchObject({ assignee: bob })
  })

  it('is handed over on the open card', async () => {
    const standIn = await open('board/t1', {
      [`GET ${board}/t1`]: [card('p1')],
      [`POST ${board}/t1/actions`]: [json({ task, replayed: false })],
    })
    await chooseColleague(bob)
    await formWith('Assign').trigger('submit')
    await flushPromises()

    expect(standIn.to('POST', `${board}/t1/actions`)[0]!.body).toEqual({
      action: 'assign',
      assignee: bob,
      assignment: 3,
    })
  })

  it('keeps the name of somebody who has it and left the team', async () => {
    const hub = await open('board/t1', { [`GET ${board}/t1`]: [card(cleo)] })

    expect(page!.get('[role="radio"][value="colleague"]').attributes('aria-checked')).toBe('true')
    expect(choice().text()).toContain('Cleo')
    expect(choice().props('items')).toContainEqual({ value: cleo, label: 'Cleo', disabled: true })
    const form = formWith('Assign')
    expect(form.get('[type="submit"]').attributes('disabled')).toBeDefined()
    await form.trigger('submit')
    await flushPromises()
    expect(hub.to('POST', `${board}/t1/actions`)).toEqual([])
  })

  it.each(['board?view=table', 'board/t1'])('blocks a stale colleague on %s', async (at) => {
    const hub = await open(at, {
      [`GET ${names}`]: [json({ people: team }), left],
      [`GET ${board}/t1`]: [card('p1')],
    })
    const creating = at.includes('table')
    if (creating) await page!.get('input[aria-label="Title"]').setValue('New card')
    await chooseColleague(bob)
    const form = formWith(creating ? 'Add task' : 'Assign')
    expect(form.get('[type="submit"]').attributes('disabled')).toBeUndefined()
    document.dispatchEvent(new Event('visibilitychange'))
    await flushPromises()
    expect(form.get('[type="submit"]').attributes('disabled')).toBeDefined()
    await form.trigger('submit')
    await flushPromises()
    expect(hub.to('POST', creating ? board : `${board}/t1/actions`)).toEqual([])
  })

  it('drops a stale bulk assignment even when the cards did not change', async () => {
    const hub = await open('board', { [`GET ${names}`]: [json({ people: team }), left] }, [task])
    await page!.get('[aria-label="Select card Write the report"]').trigger('click')
    const bar = page!.getComponent(BulkActions)
    const menu = bar.getComponent({ name: 'USelect' })
    menu.vm.$emit('update:modelValue', `assign:${bob}`)
    await flushPromises()
    expect(bar.get('[type="submit"]').attributes('disabled')).toBeUndefined()
    document.dispatchEvent(new Event('visibilitychange'))
    await flushPromises()
    expect(bar.get('[type="submit"]').attributes('disabled')).toBeDefined()
    expect(menu.props('modelValue')).toBeUndefined()
    await bar.get('form').trigger('submit')
    await flushPromises()
    expect(hub.to('POST', `${board}/t1/actions`)).toEqual([])
  })

  it('shares overlapping membership reads and recovers after an error', async () => {
    const { promise: pending, resolve: finish } = Promise.withResolvers<Response>()
    const hub = await open('board?view=table', {
      [`GET ${names}`]: [refused('try_again', 503), () => pending],
    })
    expect(page!.text()).toContain('The hub cannot do this right now')
    document.dispatchEvent(new Event('visibilitychange'))
    await flushPromises()
    document.dispatchEvent(new Event('visibilitychange'))
    await flushPromises()
    finish(json({ people: team })())
    await flushPromises()
    expect(hub.to('GET', names)).toHaveLength(2)
    expect(hub.to('GET', names)[1]!.headers.get('x-unattended')).toBe('1')
    expect(page!.text()).not.toContain('The hub cannot do this right now')
    await chooseColleague(bob)
  })

  it('is not offered where nobody else is in the team', async () => {
    await open('board?view=table', { [`GET ${names}`]: [json({ people: team.slice(0, 1) })] })

    expect(radio('The agent')).toBeDefined()
    expect(radio('A colleague')).toBeUndefined()
  })

  it('says why no colleague can be chosen', async () => {
    await open('board?view=table', { [`GET ${names}`]: [refused('try_again', 503)] }, [
      { id: 't1', assignee: bob },
    ])

    expect(page!.text()).toContain('The hub cannot do this right now')
    expect(page!.text()).toContain('somebody in the team')
    expect(page!.text()).not.toContain(bob)
  })
})

describe('the people on a board', () => {
  it.each(['board', 'board?view=table', 'board?view=graph'])('have names on %s', async (at) => {
    await open(at, {}, [
      { id: 't1', assignee: bob },
      { id: 't2', assignee: cleo },
      { id: 't3', assignee: gone },
    ])

    const text = page!.text()
    for (const name of ['Bob', 'Cleo', 'someone who is gone']) expect(text).toContain(name)
    for (const id of ids) expect(text).not.toContain(id)
  })

  it('have names everywhere on a card', async () => {
    await open('board/t1', {
      [`GET ${board}/t1`]: [
        card(bob, {
          comments: [comment('c1', bob), comment('c2', 'p1'), comment('c3', gone)],
          attempts: [
            {
              who: cleo,
              result: 'Written.',
              note: null,
              note_code: null,
              answer: 'accepted',
              revision: 1,
              model: null,
              cost_micro: null,
            },
          ],
          run: { conversation: 'task-1', turn_id: 'u1', state: 'done', started_by: cleo },
          history: [
            { change: 'create', who: bob, at: 1_700_000_000, detail: null },
            { change: 'assign', who: 'p1', at: 1_700_000_100, detail: cleo },
            { change: 'accept', who: bob, at: 1_700_000_200, detail: null },
          ],
        }),
      ],
    })

    const text = page!.text().replace(/\s+/g, ' ')
    expect(text).toContain('started by Cleo')
    expect(text).toContain('Revision 1 by Cleo')
    expect(text).toContain('create by Bob')
    expect(text).toContain('assign Cleo by me')
    expect(page!.findAll('li bdi').map((author) => author.text())).toEqual([
      'Bob',
      'Ann',
      'someone who is gone',
    ])
    for (const id of ids) expect(page!.html()).not.toContain(`>${id}<`)
    for (const id of ids) expect(text).not.toContain(id)
  })

  it('are read again once for somebody new, and not for the gone', async () => {
    const standIn = await open(
      'board',
      { [`GET ${names}`]: [json({ people: team.slice(0, 1) }), json({ people: team })] },
      [
        { id: 't1', assignee: bob },
        { id: 't2', assignee: gone },
      ],
    )

    await vi.waitFor(() => expect(page!.text()).toContain('Bob'))
    expect(standIn.to('GET', names)).toHaveLength(2)
  })
})
