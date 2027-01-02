import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { RouterView } from 'vue-router'
import ResultCheckFields from '~/components/ResultCheckFields.vue'
import { useSessionStore } from '~/stores/session'
import { checks, hubStandIn, json } from '../hubStandIn'

const team = '/api/v1/teams/ops/board'
const own = '/api/v1/board'
const task = {
  id: 't1',
  title: 'Export the totals',
  body: 'Include March.',
  status: 'ready',
  assignee: 'agent',
  assignment: 0,
  revision: 0,
  model: 'Swift',
  model_source: 'card',
  waits_for: [],
  block: null,
  comment_count: 0,
  review_required: true,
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
const check = {
  by: ['person'],
  missing: ['result', 'person'],
  evidence: false,
  criteria: task.body,
  policy: null as object | null,
}

let page: VueWrapper

afterEach(() => {
  page?.unmount()
  useNuxtApp().$i18n.locale.value = 'en'
  vi.unstubAllGlobals()
})

async function open(route: string, routes: Parameters<typeof hubStandIn>[0]) {
  const model = { model: 'Swift', models: ['Swift'], can_edit: true }
  const hub = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1' })],
    ...Object.fromEntries(
      [team, own].flatMap((board) => [
        [`GET ${board}`, [json({ tasks: [] })]],
        [`GET ${board}/model`, [json(model)]],
        [`POST ${board}`, [json({ task, replayed: false })]],
      ]),
    ),
    ...routes,
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  page = await mountSuspended(RouterView, { route })
  await flushPromises()
  return hub
}

const form = () => page.getComponent(ResultCheckFields)
const radio = (by: string) => form().get(`[role="radio"][value="${by}"]`)
const field = (label: string) => form().get(`[aria-label="${label}"]`)

async function newCard(offered: object = checks, board = team) {
  const route = board === team ? '/teams/ops/board?view=table' : '/board?view=table'
  const hub = await open(route, { [`GET ${board}/checks`]: [json(offered)] })
  await page.get('[aria-label="Title"]').setValue(task.title)
  await page.get('[role="radio"][value="agent"]').trigger('click')
  await flushPromises()
  return hub
}

async function sent(hub: ReturnType<typeof hubStandIn>, board = team) {
  await page.get('form').trigger('submit')
  await flushPromises()
  return hub.to('POST', board).map((one) => (one.body as { check?: object }).check)
}

/** The list of agents opens in a portal, so the test chooses in its place. */
function choose(label: string, agent: string) {
  const select = form()
    .findAllComponents({ name: 'USelect' })
    .find((one) => one.attributes('aria-label') === label || one.html().includes(label))!
  select.vm.$emit('update:modelValue', agent)
  return flushPromises()
}

describe('who checks the result of a new card', () => {
  it('says in one sentence what each option does and sends only a made choice', async () => {
    const hub = await newCard()
    expect(radio('nobody').attributes('aria-checked')).toBe('true')
    for (const words of [
      'done as soon as the agent finishes',
      'until your command succeeds or a model finds the criterion met',
      'approves it or returns it with feedback',
      'waits until a person accepts it',
    ])
      expect(form().text()).toContain(words)
    expect(await sent(hub)).toEqual([undefined])
  })

  it('sends a person with evidence, and no marker in the body', async () => {
    const hub = await newCard()
    await radio('person').trigger('click')
    await form().get('[role="checkbox"]').trigger('click')
    expect(await sent(hub)).toEqual([{ by: 'person', evidence: true }])
    expect(hub.to('POST', team)[0]!.body).toMatchObject({ body: '' })
  })

  it('counts evidence as the choice of a person where one checks anyway', async () => {
    const hub = await newCard({ ...checks, default: 'person', person_accepts: true })
    expect(radio('person').attributes('aria-checked')).toBe('true')
    await form().get('[role="checkbox"]').trigger('click')
    expect(await sent(hub)).toEqual([{ by: 'person', evidence: true }])
  })

  it('takes the settings of a checking agent from fields', async () => {
    const hub = await newCard()
    await radio('agent').trigger('click')
    expect(await sent(hub)).toEqual([])
    expect(page.text()).toContain('The field "reviewer" is not valid.')
    await choose('Reviewer', 'company/reviewer')
    await field('What to check, one per line').setValue('totals\n\n rounding ')
    await field('Budget in dollars').setValue('2')
    await field('Deadline').setValue('2027-01-02T10:30')
    const settings = {
      by: 'agent',
      reviewer: 'company/reviewer',
      checks: ['totals', 'rounding'],
      max_attempts: 3,
      budget_micro: 2_000_000,
      deadline: new Date(2027, 0, 2, 10, 30).getTime() / 1000,
    }
    await choose('Verifier', 'company/verifier')
    await field('Repository').setValue('acme/export')
    await field('Pull request number').setValue('42')
    await field('Commit (40 characters)').setValue('a'.repeat(40))
    expect(await sent(hub)).toEqual([
      {
        ...settings,
        verifier: 'company/verifier',
        repo: 'acme/export',
        pull: 42,
        head_sha: 'a'.repeat(40),
      },
    ])
  })

  it('shows an option that is not there with its reason', async () => {
    const reasons = ['acceptance_required', null, 'full_autonomy_required', null] as const
    await newCard(
      {
        ...checks,
        default: 'person',
        options: checks.options.map((one, at) => ({ ...one, reason: reasons[at] })),
      },
      own,
    )
    for (const by of ['nobody', 'agent']) expect(radio(by).attributes('disabled')).toBeDefined()
    // The hub checks the result of a personal card too.
    for (const by of ['automatic', 'person'])
      expect(radio(by).attributes('disabled')).toBeUndefined()
    expect(form().text()).toContain('a person accepts every result here')
    expect(form().text()).toContain('needs full autonomy')
    // The result of a personal card is accepted without evidence.
    expect(form().find('[role="checkbox"]').exists()).toBe(false)
  })

  it.each(['make test', ''])(
    'sends an automatic personal check with command %j',
    async (command) => {
      const hub = await newCard(checks, own)
      await radio('automatic').trigger('click')
      await field('Criterion').setValue('All tests pass')
      if (command) await field('Check command').setValue(command)
      expect(await sent(hub, own)).toEqual([
        {
          by: 'automatic',
          criterion: 'All tests pass',
          check_command: command || null,
          max_cycles: 20,
          deadline: null,
          budget_micro: null,
        },
      ])
    },
  )

  it('sends the choice for a personal card too', async () => {
    const hub = await newCard(checks, own)
    await radio('person').trigger('click')
    expect(await sent(hub, own)).toEqual([{ by: 'person' }])
  })
})

describe('the check of a card', () => {
  const shown = (over: object = {}) =>
    json({
      task: { ...task, ...over },
      comments: [],
      can_edit: true,
      attempts: [],
      run: null,
      plan,
      cycles: [],
      cost_micro: 0,
      check,
      ...over,
    })

  it('names who checks and what is still missing, in both languages', async () => {
    await open('/teams/ops/board/t1', { [`GET ${team}/t1`]: [shown()] })
    expect(page.text()).toContain('Who checks the result')
    expect(page.text()).toContain('the result of the agent')
    expect(page.text()).toContain('acceptance by a person')
    useNuxtApp().$i18n.locale.value = 'ru'
    await flushPromises()
    expect(page.text()).toContain('Кто проверяет результат')
    expect(page.text()).toContain('приёмка человеком')
  })

  it('shows the settings of the agents instead of the marker', async () => {
    const policy = {
      verifier: 'company/verifier',
      reviewer: 'company/reviewer',
      checks: ['totals'],
      max_attempts: 3,
      deadline: 1893456000,
      budget_micro: 500000,
      artifact: null,
      change: 'acme/export#42@aaa',
    }
    const body = '[agent-review]\n{"verifier":"company/verifier"}\nInclude March.'
    await open('/teams/ops/board/t1', {
      [`GET ${team}/t1`]: [
        shown({
          status: 'review',
          body,
          check: {
            by: ['verifier', 'reviewer'],
            missing: ['reviewer'],
            evidence: true,
            criteria: 'Include March.',
            policy,
          },
        }),
      ],
    })
    expect(page.text()).toContain('Verifier, then reviewer')
    expect(page.text()).toContain('acme/export#42@aaa')
    expect(page.text()).toContain('approval by the reviewer')
    expect(page.text()).not.toContain('approval by the verifier')
    expect(page.text()).toContain('Include March.')
    expect(page.text()).not.toContain('[agent-review]')
    await page
      .findAll('button')
      .find((one) => one.text() === 'Edit task')!
      .trigger('click')
    expect(page.find('[aria-label="Title"]').exists()).toBe(true)
    expect(page.find('[aria-label="Body"]').exists()).toBe(false)
  })
})
