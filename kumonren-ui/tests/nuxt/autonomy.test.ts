import type { VueWrapper } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import AutonomyPage from '~/pages/autonomy.vue'
import { type hubStandIn, json, refused } from '../hubStandIn'
import {
  button,
  choice,
  cleanUp,
  done,
  installation,
  opened,
  settings,
  show,
  start,
  unfold,
  waiting,
} from '../autonomyHub'

afterEach(cleanUp)

describe('autonomy page', () => {
  it('offers three levels and keeps the fine tuning folded', async () => {
    start({ 'GET /api/v1/autonomy': [settings()] })
    const page = await opened()

    expect(choice(page, 'Mode', 'limited').attributes('aria-checked')).toBe('true')
    for (const level of ['Limited', 'Full', 'Yolo']) expect(page.text()).toContain(level)
    expect(page.text()).not.toContain('Blocked and failed cards')
    expect(page.text()).not.toContain('Undo all changes')
    expect(page.text()).toContain('It stops at your budget and never raises it.')
    expect(page.text()).toContain('It can use only what your rights allow.')
    expect(page.text()).toContain('They wait for that person.')

    await unfold(page)

    for (const group of [
      'Work with cards',
      'Actions outside',
      'Conversations',
      'What the agent learns',
    ])
      expect(page.text()).toContain(group)
    expect(page.findAll('[data-aspect]')).toHaveLength(17)
    expect(page.text()).toContain('The card stays on the board and waits for you.')
  })

  it('shows the saved delegation depth and lets the person change it', async () => {
    const path = '/api/v1/autonomy/delegation'
    const { to } = start({
      'GET /api/v1/autonomy': [settings()],
      [`GET ${path}`]: [json({ max_depth: 1 }), json({ max_depth: 2 })],
      [`PUT ${path}`]: [done],
    })
    const page = await opened()
    await vi.waitFor(() => expect(page.find('input[type="number"]').exists()).toBe(true))
    const field = page.get<HTMLInputElement>('input[type="number"]')
    expect(field.element.value).toBe('1')
    await field.setValue(2)
    await page.get('form:has(input[type="number"])').trigger('submit')
    await vi.waitFor(() => {
      const [asked] = to('PUT', path)
      expect(asked?.body).toEqual({ max_depth: 2 })
      expect(asked?.headers.get('x-form-key')).toBe('key-1')
    })
    expect(field.element.value).toBe('2')
  })

  it('stores the chosen mode and reads the settings again', async () => {
    const { to } = start({
      'GET /api/v1/autonomy': [settings(), settings('full')],
      'PUT /api/v1/autonomy/mode': [done],
    })
    const page = await opened()

    await choice(page, 'Mode', 'full').trigger('click')

    await vi.waitFor(() =>
      expect(choice(page, 'Mode', 'full').attributes('aria-checked')).toBe('true'),
    )
    const [asked] = to('PUT', '/api/v1/autonomy/mode')
    expect(asked?.body).toEqual({ mode: 'full' })
    expect(asked?.headers.get('x-form-key')).toBe('key-1')
  })

  it('states the risk of Yolo before it is chosen, and stores it', async () => {
    const { to } = start({
      'GET /api/v1/autonomy': [settings('full'), settings('yolo'), settings('limited')],
      'PUT /api/v1/autonomy/mode': [done],
    })
    const page = await opened()
    expect(page.text()).toContain('Your “Ask me” settings and tool rules still apply')
    expect(page.text()).toContain(
      'When no rule requires confirmation, text in a hostile page or mail can lead the agent to delete',
    )

    await choice(page, 'Mode', 'yolo').trigger('click')
    await vi.waitFor(() =>
      expect(choice(page, 'Mode', 'yolo').attributes('aria-checked')).toBe('true'),
    )
    await choice(page, 'Mode', 'limited').trigger('click')
    await vi.waitFor(() =>
      expect(choice(page, 'Mode', 'limited').attributes('aria-checked')).toBe('true'),
    )

    const asked = to('PUT', '/api/v1/autonomy/mode').map((one) => one.body)
    expect(asked).toEqual([{ mode: 'yolo' }, { mode: 'limited' }])
  })

  it('sets one aspect and shows the words of the chosen value', async () => {
    const { to } = start({
      'GET /api/v1/autonomy': [settings(), settings('limited', { stuck: { value: 'agent' } })],
      'PUT /api/v1/autonomy/aspects/stuck': [done],
    })
    const page = await opened()
    await unfold(page)

    await choice(page, 'Blocked and failed cards', 'agent').trigger('click')

    await vi.waitFor(() => expect(page.text()).toContain('The agent reads why the card stopped'))
    expect(to('PUT', '/api/v1/autonomy/aspects/stuck')[0]?.body).toEqual({ value: 'agent' })
  })

  it('makes inherited Ask me explicit and resets it without choosing Agent decides', async () => {
    const { to } = start({
      'GET /api/v1/autonomy': [
        settings(),
        settings('limited', { review: { changed: true } }),
        settings(),
      ],
      'PUT /api/v1/autonomy/aspects/review': [done, done],
    })
    const page = await opened()
    await unfold(page)

    const row = page.get('[data-aspect="review"]')
    const keepAsking = () => row.findAll('button').find((one) => one.text() === 'Always ask me')
    await keepAsking()!.trigger('click')
    await vi.waitFor(() => expect(keepAsking()).toBeUndefined())
    await row.get('button[aria-label^="Back to the mode:"]').trigger('click')
    await vi.waitFor(() => expect(keepAsking()).toBeDefined())
    expect(to('PUT', '/api/v1/autonomy/aspects/review').map((asked) => asked.body)).toEqual([
      { value: 'ask' },
      { value: null },
    ])
  })

  it('marks a change, takes one back and takes all back', async () => {
    const changed = settings('limited', {
      stuck: { value: 'agent', changed: true },
      ask: { value: 'agent', changed: true },
    })
    const { to } = start({
      'GET /api/v1/autonomy': [changed, changed, settings()],
      'PUT /api/v1/autonomy/aspects/ask': [done],
      'DELETE /api/v1/autonomy/changes': [done],
    })
    const page = await opened()
    expect(page.text()).toContain('2 changes below')
    await unfold(page)

    await page.get('button[aria-label="Back to the mode: Questions from a card"]').trigger('click')
    await vi.waitFor(() => expect(to('GET', '/api/v1/autonomy')).toHaveLength(2))
    expect(to('PUT', '/api/v1/autonomy/aspects/ask')[0]?.body).toEqual({ value: null })

    await button(page, 'Undo all changes')!.trigger('click')

    await vi.waitFor(() => expect(page.text()).not.toContain('2 changes below'))
    expect(to('DELETE', '/api/v1/autonomy/changes')).toHaveLength(1)
    expect(button(page, 'Undo all changes')).toBeUndefined()
  })

  it('shows a locked aspect with the reason of the hub and no choice', async () => {
    start({
      'GET /api/v1/autonomy': [
        settings('full', { send: { value: 'ask', locked: 'Company rule' } }),
      ],
    })
    const page = await opened()
    await unfold(page)

    const row = page.get('[data-aspect="send"]')
    expect(row.text()).toContain('Always asks you')
    expect(row.text()).toContain('Company rule')
    expect(row.text()).toContain('You see the text and the receiver')
    expect(row.find('[role="radio"]').exists()).toBe(false)
  })

  it('adds, changes and removes the rule of a tool', async () => {
    const tool = { tool: 'jira/create_issue', value: 'ask' }
    const { to } = start({
      'GET /api/v1/autonomy': [settings(), settings('limited', {}, [tool])],
      'PUT /api/v1/autonomy/tools': [done],
    })
    const page = await opened()
    await unfold(page)

    await page.get('input[aria-label="Tool"]').setValue('  jira/create_issue ')
    await page.get('form').trigger('submit')
    await vi.waitFor(() => expect(page.text()).toContain('jira/create_issue'))
    expect((page.get('input[aria-label="Tool"]').element as HTMLInputElement).value).toBe('')

    await choice(page, 'jira/create_issue', 'agent').trigger('click')
    await vi.waitFor(() => expect(to('PUT', '/api/v1/autonomy/tools')).toHaveLength(2))
    await page.get('button[aria-label="Remove the rule of jira/create_issue"]').trigger('click')

    await vi.waitFor(() => expect(to('PUT', '/api/v1/autonomy/tools')).toHaveLength(3))
    expect(to('PUT', '/api/v1/autonomy/tools').map((one) => one.body)).toEqual([
      { tool: 'jira/create_issue', value: 'ask' },
      { tool: 'jira/create_issue', value: 'agent' },
      { tool: 'jira/create_issue', value: null },
    ])
  })

  it('keeps the typed tool and says why the hub refused it', async () => {
    start({
      'GET /api/v1/autonomy': [settings()],
      'PUT /api/v1/autonomy/tools': [refused('invalid_tool', 422)],
    })
    const page = await opened()
    await unfold(page)

    await page.get('input[aria-label="Tool"]').setValue('jira')
    await page.get('form').trigger('submit')

    await vi.waitFor(() =>
      expect(page.get('[role="alert"]').text()).toContain('Write the tool as server/tool.'),
    )
    expect((page.get('input[aria-label="Tool"]').element as HTMLInputElement).value).toBe('jira')
  })

  it('says that the settings were not read', async () => {
    start({ 'GET /api/v1/autonomy': [refused('try_again', 503)] })
    const page = await show(AutonomyPage)

    await vi.waitFor(() => expect(page.get('[role="alert"]').text()).toContain('Try again'))
  })
})

describe('cards that wait when autonomy is turned on', () => {
  const full = (routes: Parameters<typeof hubStandIn>[0] = {}) =>
    start({
      'GET /api/v1/autonomy': [settings(), settings('full'), settings()],
      'PUT /api/v1/autonomy/mode': [done],
      [`GET ${waiting}`]: [json({ cards: 3 }), json({ cards: 0 })],
      ...routes,
    })
  const turnOn = async (page: VueWrapper) => {
    await choice(page, 'Mode', 'full').trigger('click')
    await vi.waitFor(() => expect(page.text()).toContain('3 cards already wait for you'))
  }

  it('offers to hand them over and does it once', async () => {
    const { to } = full({ [`POST ${waiting}`]: [json({ cards: 3 })] })
    const page = await opened()
    expect(to('GET', waiting)).toHaveLength(0)

    await turnOn(page)
    await button(page, 'Hand them over')!.trigger('click')

    await vi.waitFor(() => expect(page.text()).toContain('3 cards handed to the agent.'))
    expect(page.text()).not.toContain('already wait')
    expect(to('POST', waiting)).toHaveLength(1)
    expect(to('POST', waiting)[0]?.headers.get('x-form-key')).toBe('key-1')
  })

  it('leaves them to the person who says so', async () => {
    const { to } = full()
    const page = await opened()
    await turnOn(page)

    await button(page, 'Leave them to me')!.trigger('click')

    expect(page.text()).not.toContain('already wait')
    expect(to('POST', waiting)).toHaveLength(0)
  })

  it('takes the offer back when the person turns it off', async () => {
    full()
    const page = await opened()
    await turnOn(page)

    await choice(page, 'Mode', 'limited').trigger('click')

    await vi.waitFor(() => expect(page.text()).not.toContain('already wait'))
  })

  it('offers after one aspect is given to the agent', async () => {
    start({
      'GET /api/v1/autonomy': [settings()],
      'PUT /api/v1/autonomy/aspects/stuck': [done],
      [`GET ${waiting}`]: [json({ cards: 1 })],
    })
    const page = await opened()
    await unfold(page)

    await choice(page, 'Blocked and failed cards', 'agent').trigger('click')

    await vi.waitFor(() => expect(page.text()).toContain('1 card already waits for you'))
  })
})

describe('words about results in review', () => {
  it.each(['full', 'critical'])(
    'says that ordinary cards finish without review at %s',
    async (level) => {
      start({
        'GET /api/v1/autonomy': [settings()],
        'GET /api/v1/agents': [installation(level)],
      })
      const page = await opened()
      await unfold(page)

      expect(page.get('[data-aspect="review"]').text()).toContain('finish without review')
    },
  )

  it.each(['reversible', 'read'])(
    'says that the person accepts each result at %s',
    async (level) => {
      start({
        'GET /api/v1/autonomy': [settings()],
        'GET /api/v1/agents': [installation(level)],
      })
      const page = await opened()
      await unfold(page)

      expect(page.get('[data-aspect="review"]').text()).toContain('You accept each result')
    },
  )
})
