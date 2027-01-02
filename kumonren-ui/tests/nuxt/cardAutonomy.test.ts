import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { RouterView } from 'vue-router'
import LimitSelect from '~/components/LimitSelect.vue'
import TaskHistory from '~/components/TaskHistory.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json } from '../hubStandIn'
import { boardPeople } from '../boardPeople'

const card = {
  id: 't1',
  title: 'Write the report',
  body: 'By Friday.',
  status: 'done',
  assignee: 'agent',
  assignment: 3,
  revision: 0,
  model: 'Swift',
  model_source: 'card',
  waits_for: [],
  block: null,
  review_required: false,
  comment_count: 0,
  lease_expired: false,
}
let page: VueWrapper

afterEach(() => {
  page?.unmount()
  vi.unstubAllGlobals()
})

async function open(
  rule: { mode: string; quote: string | null } | null,
  autonomy: Record<string, unknown> | undefined = undefined,
  status = 'done',
) {
  const hub = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1' })],
    'GET /api/v1/board/model': [json({ model: null, models: ['Swift'], can_edit: true })],
    'GET /api/v1/board/t1': [
      json({
        task: { ...card, status },
        attempts: [],
        comments: [],
        plan: { mode: 'classic', criterion: null, cycles: null, budget_micro: null },
        cycles: [],
        cost_micro: 0,
        can_edit: false,
        run: null,
        history: [],
        delegation: null,
        rule,
        autonomy,
      }),
    ],
    'PUT /api/v1/board/t1/autonomy': [() => new Response(null, { status: 204 })],
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  page = await mountSuspended(RouterView, { route: '/board/t1' })
  await flushPromises()
  await vi.waitFor(() => expect(page.text()).toContain('By Friday.'))
  return hub
}

describe('the autonomy rule of a personal card', () => {
  it('shows the mode that holds and the words that asked for it', async () => {
    await open({ mode: 'full', quote: 'solve problems yourself' })

    expect(page.text()).toContain('Autonomy for this card: Full')
    expect(page.text()).toContain('You wrote: “solve problems yourself”')
  })

  it('shows a mode that was set without words', async () => {
    await open({ mode: 'ask', quote: null })

    expect(page.text()).toContain('Autonomy for this card: Ask me about everything')
    expect(page.text()).not.toContain('You wrote')
  })

  it('says nothing where the card follows the settings', async () => {
    await open(null)

    expect(page.text()).not.toContain('Autonomy for this card')
  })
})

describe('the limit of a card', () => {
  const limits = {
    installation: 'full',
    team: 'reversible',
    card: null,
    effective: 'reversible',
    asks: ['final', 'send'],
  }

  it('shows the limits that meet and what the agent asks about', async () => {
    await open(null, limits, 'ready')

    expect(page.text()).toContain('Your team: Ask before what cannot be undone')
    expect(page.text()).toContain('What holds: Ask before what cannot be undone')
    expect(page.text()).not.toContain('Your company:')
    expect(page.text()).toMatch(/The agent asks about: .+, .+\./)
  })

  it('shows Critical as inherited, not as a choice for the card', async () => {
    await open(
      null,
      { ...limits, installation: 'critical', team: null, effective: 'critical', asks: ['final'] },
      'ready',
    )
    expect(page.text()).toContain('Your company: Ask before critical actions')
    expect(page.text()).toContain('What holds: Ask before critical actions')
    const select = page.getComponent(LimitSelect).getComponent({ name: 'USelect' })
    expect(select.props('items').map(({ value }: { value: string }) => value)).toEqual([
      'none',
      'reversible',
      'read',
    ])
  })

  it('sends the chosen limit and none of the card as null', async () => {
    const hub = await open(null, { ...limits, card: 'read', effective: 'read' }, 'ready')
    const select = page.getComponent(LimitSelect)

    await select.props('save')('reversible')
    await select.props('save')(null)

    const sent = hub.to('PUT', '/api/v1/board/t1/autonomy')
    expect(sent.map((call) => call.body)).toEqual([{ level: 'reversible' }, { level: null }])
  })

  it('offers no change of a card that has ended', async () => {
    await open(null, limits)

    expect(page.find('[aria-label="Limit for this card"]').exists()).toBe(false)
    expect(page.text()).toContain('Limit for this card:No limit')
  })
})

describe('decisions of the agent in the history of a card', () => {
  const words: Record<string, string> = {
    restart: 'started the card again',
    drop: 'dropped the card',
    correct: 'corrected the card',
    model: 'chose another model',
    split: 'split the card into parts',
    answer: 'answered a question',
    accept: 'accepted the result',
    send_back: 'sent the result back',
    idea: 'wrote out an idea and started it',
    plan: 'started a plan',
    grow: 'added a card to a running plan',
    final: 'made a change that cannot be undone',
    send: 'sent a message in your name',
    sched: 'changed a schedule',
    skill: 'put a new skill to use',
  }

  it('names each of them', async () => {
    const history = Object.keys(words).map((detail) => ({
      change: 'agent_decision',
      who: 'agent',
      at: 1_700_000_000,
      detail,
    }))
    page = await mountSuspended(TaskHistory, {
      props: { history, people: boardPeople(), personal: true },
    })

    const lines = page.findAll('li').map((line) => line.text())
    Object.values(words).forEach((text, at) =>
      expect(lines[at]).toContain(`decided for you: ${text} by the agent`),
    )
  })

  it('keeps a code that this page does not know', async () => {
    const history = [{ change: 'agent_decision', who: 'agent', at: 1, detail: 'teleport' }]
    page = await mountSuspended(TaskHistory, {
      props: { history, people: boardPeople(), personal: true },
    })

    expect(page.get('li').text()).toContain('decided for you: teleport by the agent')
  })
})
