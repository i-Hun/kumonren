import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import TaskPage from '~/pages/teams/[team]/board/[task].vue'
import BoardPage from '~/pages/teams/[team]/board/index.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, refused } from '../hubStandIn'

const board = '/api/v1/teams/ops/board'
const one = `${board}/t1`
const actions = `${one}/actions`

const task = {
  id: 't1',
  title: 'Fix the build',
  body: 'It is red.',
  status: 'ready',
  assignee: 'agent',
  assignment: 1,
  revision: 0,
  comment_count: 0,
  review_required: true,
  waits_for: [] as string[],
  block: null as { reason: string; note: string } | null,
}
const classic = {
  mode: 'classic',
  criterion: null,
  check_command: null,
  max_cycles: null,
  budget_micro: null,
  deadline: null,
  start_at: null as number | null,
  start_note: null as string | null,
}
const goal = { ...classic, mode: 'goal', criterion: 'Tests pass', max_cycles: 20 }

function shown(over: object = {}) {
  const empty = { comments: [], can_edit: true, attempts: [], run: null }
  return json({
    task: { ...task, model: 'Swift', model_source: 'card', ...over },
    ...empty,
    plan: classic,
    cycles: [],
    cost_micro: 0,
    stop_reason: null,
    ...over,
  })
}

let page: VueWrapper | undefined

afterEach(() => {
  page?.unmount()
  page = undefined
  vi.unstubAllGlobals()
})

async function mounted(
  component: Parameters<typeof mountSuspended>[0],
  route: string,
  routes: Parameters<typeof hubStandIn>[0],
) {
  const hub = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1' })],
    [`GET ${board}`]: [json({ tasks: [] })],
    [`GET ${board}/model`]: [json({ model: null, models: ['Swift'], can_edit: true })],
    ...routes,
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  page = await mountSuspended(component, { route })
  await flushPromises()
  return { hub, page }
}

const openTask = (routes: Parameters<typeof hubStandIn>[0]) =>
  mounted(TaskPage, '/teams/ops/board/t1', routes)

async function button(label: string) {
  const find = () => page!.findAll('button').find((found) => found.text() === label)
  await vi.waitFor(() => expect(find()).toBeDefined())
  return find()!
}
const labels = () => page!.findAll('button').map((found) => found.text())
const field = (label: string) => page!.find<HTMLInputElement>(`[aria-label="${label}"]`)
const radio = (value: string) => page!.find(`button[role="radio"][value="${value}"]`)
const submit = async (label: string) => {
  await button(label)
  await page!
    .findAll('form')
    .find((form) => form.text().includes(label))!
    .trigger('submit')
}

describe('a new card for the agent', () => {
  const open = async () => {
    const mountedBoard = await mounted(BoardPage, '/teams/ops/board', {
      [`POST ${board}`]: [refused('invalid_criterion', 422), json({ task, replayed: false })],
    })
    await (await button('Table')).trigger('click')
    return mountedBoard
  }

  async function fill() {
    await button('Add task')
    await field('Title').setValue('Fix the build')
    await radio('agent').trigger('click')
    await flushPromises()
  }

  it('shows what holds without a choice and offers none for a task of a person', async () => {
    const { hub } = await open()
    await button('Add task')
    expect(radio('automatic').exists()).toBe(false)
    await fill()
    expect(page!.findAll('[value="nobody"][aria-checked="true"]')).toHaveLength(1)
    await submit('Add task')
    await vi.waitFor(() => expect(hub.to('POST', board)).toHaveLength(1))
    expect(hub.to('POST', board)[0]!.body).not.toHaveProperty('check')
  })

  it('sends its goal and shows what the hub refuses next to the form', async () => {
    const { hub } = await open()
    await fill()
    await radio('automatic').trigger('click')
    expect(field('Cycle limit').element.value).toBe('20')
    await field('Check command').setValue('make test')
    await field('Budget in dollars').setValue('2')
    await submit('Add task')

    await vi.waitFor(() => expect(page!.text()).toContain('The field "criterion" is not valid.'))
    expect(hub.to('POST', board)[0]!.body).toMatchObject({
      assignee: 'agent',
      check: {
        by: 'automatic',
        criterion: '',
        check_command: 'make test',
        max_cycles: 20,
        budget_micro: 2_000_000,
        deadline: null,
      },
    })
    expect(field('Check command').element.value).toBe('make test')
  })

  it('sends nothing with a budget that is no amount of money', async () => {
    const { hub } = await open()
    await fill()
    await radio('automatic').trigger('click')
    await field('Budget in dollars').setValue('a lot')
    await submit('Add task')

    await vi.waitFor(() => expect(page!.text()).toContain('The field "budget_micro" is not valid.'))
    expect(hub.to('POST', board)).toHaveLength(0)
  })
})

describe('the plan of a card', () => {
  const done = json({ task, replayed: false })

  it('does not start the agent before confirmation', async () => {
    const { hub, page } = await openTask({ [`GET ${one}`]: [shown()], [`POST ${actions}`]: [done] })
    await (await button('Start')).trigger('click')
    await flushPromises()
    expect(hub.to('POST', actions)).toEqual([])
    expect(page.text()).toContain('budget')
    await (await button('Start agent')).trigger('click')
    await vi.waitFor(() =>
      expect(hub.to('POST', actions)[0]?.body).toEqual({
        action: 'start',
        revision: 0,
        assignment: 1,
        model: 'Swift',
      }),
    )
  })

  it('is changed before the start, with the revision that is shown', async () => {
    const { hub } = await openTask({
      [`GET ${one}`]: [shown()],
      [`POST ${actions}`]: [done],
    })
    await (await button('Change plan')).trigger('click')
    await radio('goal').trigger('click')
    await field('Criterion').setValue('Tests pass')
    await submit('Save plan')

    await vi.waitFor(() => expect(hub.to('POST', actions)).toHaveLength(1))
    expect(hub.to('POST', actions)[0]!.body).toMatchObject({
      action: 'plan',
      revision: 0,
      plan: { mode: 'goal', criterion: 'Tests pass', max_cycles: 20 },
    })
  })

  it('refreshes a ready card without replacing the plan being typed', async () => {
    const { hub, page } = await openTask({
      [`GET ${one}`]: [
        shown({ plan: goal }),
        shown({ plan: { ...goal, start_at: 1800000000 } }),
        shown({ assignee: null, assignment: 2 }),
        shown({ status: 'cancelled', assignee: null, assignment: 2 }),
      ],
    })
    await (await button('Change plan')).trigger('click')
    await field('Criterion').setValue('Keep this draft')
    await vi.waitFor(() => expect(page.text()).toContain('Starts at'), { timeout: 8000 })
    expect(hub.to('GET', one)[1]?.headers.get('x-unattended')).toBe('1')
    expect(field('Criterion').element.value).toBe('Keep this draft')
    await vi.waitFor(() => expect(page.text()).toContain('nobody'), { timeout: 8000 })
    expect(labels()).not.toContain('Start')
    await vi.waitFor(() => expect(page.text()).toContain('cancelled'), { timeout: 8000 })
    expect(labels()).not.toContain('Assign')
  })

  it('keeps a Goal draft and local start time but not consent across reassignment', async () => {
    let assignment = 1
    const { hub, page } = await openTask({
      [`GET ${one}`]: [() => shown({ assignment, assignee: assignment === 2 ? null : 'agent' })()],
    })
    await (await button('Change plan')).trigger('click')
    await radio('goal').trigger('click')
    await field('Criterion').setValue('All checks pass')
    await field('Start at').setValue('2027-01-02T10:30')
    await submit('Schedule')
    expect(labels()).toContain('Schedule agent')

    assignment = 2
    await vi.waitFor(() => expect(page.text()).toContain('nobody'), { timeout: 8000 })
    expect(page.text()).not.toContain('No automatic check')
    expect(field('Criterion').exists()).toBe(false)
    expect(labels()).not.toContain('Schedule agent')
    expect(labels()).not.toContain('Schedule')

    assignment = 3
    await vi.waitFor(() => expect(labels()).toContain('Schedule'), { timeout: 8000 })
    expect(labels()).not.toContain('Schedule agent')
    expect(field('Criterion').exists()).toBe(true)
    expect(field('Criterion').element.value).toBe('All checks pass')
    expect(field('Start at').element.value).toBe('2027-01-02T10:30')
    expect(hub.to('POST', actions)).toEqual([])
  })

  it('drops a pending start when an idle refresh removes the start action', async () => {
    let status = 'ready'
    const { page } = await openTask({ [`GET ${one}`]: [() => shown({ status })()] })
    await (await button('Start')).trigger('click')
    expect(labels()).toContain('Start agent')
    status = 'todo'
    await vi.waitFor(() => expect(page.text()).toContain('todo'), { timeout: 8000 })
    status = 'ready'
    await vi.waitFor(() => expect(page.text()).toContain('ready'), { timeout: 8000 })
    expect(labels()).not.toContain('Start agent')
    expect(labels()).toContain('Start')
  })

  it('ignores a late ready snapshot after a cancellation', async () => {
    const late = Promise.withResolvers<Response>()
    const { hub, page } = await openTask({
      [`GET ${one}`]: [shown(), () => late.promise, shown({ status: 'cancelled' })],
      [`POST ${actions}`]: [done],
    })
    await vi.waitFor(() => expect(hub.to('GET', one)[1]?.headers.get('x-unattended')).toBe('1'), {
      timeout: 8000,
    })
    await (await button('Cancel task')).trigger('click')
    await flushPromises()
    expect(page.text()).toContain('cancelled')
    late.resolve(shown()())
    await flushPromises()
    expect(page.text()).toContain('cancelled')
    expect(labels()).not.toContain('Start')
  })

  it('schedules a start at a local time, sent as unix seconds', async () => {
    const { hub } = await openTask({
      [`GET ${one}`]: [shown()],
      [`POST ${actions}`]: [refused('invalid_start_at', 422)],
    })
    await button('Schedule')
    await field('Start at').setValue('2027-01-02T10:30')
    await submit('Schedule')
    await flushPromises()
    expect(hub.to('POST', actions)).toEqual([])
    expect(page!.text()).toContain('budget')
    await (await button('Cancel')).trigger('click')
    await flushPromises()
    expect(hub.to('POST', actions)).toEqual([])
    expect(field('Start at').element.value).toBe('2027-01-02T10:30')
    await submit('Schedule')
    await (await button('Schedule agent')).trigger('click')

    await vi.waitFor(() => expect(page!.text()).toContain('The field "start_at" is not valid.'))
    expect(hub.to('POST', actions)).toHaveLength(1)
    expect(hub.to('POST', actions)[0]!.body).toEqual({
      action: 'schedule',
      revision: 0,
      model: 'Swift',
      start_at: new Date(2027, 0, 2, 10, 30).getTime() / 1000,
    })
  })

  it('shows the scheduled time and the note, and unschedules', async () => {
    const at = new Date(2027, 0, 2, 10, 30).getTime() / 1000
    const note = '<img src="x"> the member may not start it'
    const { hub } = await openTask({
      [`GET ${one}`]: [shown({ plan: { ...classic, start_at: at, start_note: note } })],
      [`POST ${actions}`]: [done],
    })
    await button('Unschedule')
    expect(page!.text()).toContain(new Date(at * 1000).toLocaleString('en-US'))
    expect(page!.text()).toContain(note)
    expect(page!.find('img').exists()).toBe(false)
    await (await button('Unschedule')).trigger('click')

    await vi.waitFor(() => expect(hub.to('POST', actions)).toHaveLength(1))
    expect(hub.to('POST', actions)[0]!.body).toEqual({ action: 'stop', revision: 0 })
  })

  it('cannot be changed once the card has started', async () => {
    await openTask({ [`GET ${one}`]: [shown({ status: 'running' })] })
    await button('Stop')
    expect(page!.text()).toContain('No automatic check')
    for (const label of ['Change plan', 'Schedule', 'Unschedule'])
      expect(labels()).not.toContain(label)
  })
})

describe('a card with a goal', () => {
  const html = '<img src="x" onerror="alert(1)">'
  const cycle = {
    revision: 1,
    cycle: 1,
    turn_id: 'u1',
    verdict: 'failed',
    gaps: `gaps ${html}`,
    exit_code: 2,
    output: `output ${html}`,
    cost_micro: 2100,
  }
  const open = {
    ...cycle,
    cycle: 2,
    turn_id: null,
    verdict: null,
    gaps: null,
    exit_code: null,
    output: null,
    cost_micro: 0,
  }

  it('shows its limits, cycles, total cost and why it stopped, all as text', async () => {
    await openTask({
      [`GET ${one}`]: [
        shown({
          status: 'blocked',
          block: { reason: 'needs_input', note: 'goal: the cycle limit' },
          plan: { ...goal, max_cycles: 2, budget_micro: 1_500_000 },
          cycles: [cycle, open],
          cost_micro: 5000,
          stop_reason: `goal: the cycle limit ${html}`,
        }),
      ],
    })

    await vi.waitFor(() => expect(page!.text()).toContain('Cycles'))
    const text = page!.text()
    for (const part of [
      'Automatic check',
      'Tests pass',
      'A model judges the result',
      'Cycle limit: 2',
      'Budget: $1.50',
      'Cycle 1',
      'failed',
      `gaps ${html}`,
      'Cost: $0.0021',
      'Cycle 2',
      'not checked yet',
      'Total cost: $0.005',
      'Blocked, needs input',
      'goal: the cycle limit',
    ])
      expect(text).toContain(part)
    expect(page!.find('details pre').text()).toBe(`output ${html}`)
    expect(page!.find('details').attributes('open')).toBeUndefined()
    expect(page!.find('img').exists()).toBe(false)
  })

  it('waits for a person after it passed', async () => {
    await openTask({
      [`GET ${one}`]: [
        shown({ status: 'review', plan: goal, cycles: [{ ...cycle, verdict: 'passed' }] }),
      ],
    })
    await button('Accept')
    expect(page!.text()).toContain('passed')
  })
})
