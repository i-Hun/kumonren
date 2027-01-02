import { flushPromises } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import AutonomyPage from '~/pages/autonomy.vue'
import { refused } from '../hubStandIn'
import {
  body,
  button,
  choice,
  cleanUp,
  done,
  opened,
  settings,
  show,
  start,
  unfold,
  waiting,
} from '../autonomyHub'

afterEach(cleanUp)

const mode = '/api/v1/autonomy/mode'
const inDialog = (text: string) =>
  body.findAll('[role="dialog"] button').find((one) => one.text() === text)!

describe('choosing another mode where something would be lost', () => {
  const lose = {
    'a changed setting': settings('limited', { stuck: { value: 'agent', changed: true } }),
    'a tool rule': settings('limited', {}, [{ tool: 'a/b', value: 'agent' }]),
  }

  it.each(Object.entries(lose))('asks before it removes %s', async (_, held) => {
    const { to } = start({
      'GET /api/v1/autonomy': [held, settings('full')],
      [`PUT ${mode}`]: [done],
    })
    const page = await opened()

    await choice(page, 'Mode', 'full').trigger('click')
    await flushPromises()

    expect(body.get('[role="dialog"]').text()).toContain(
      'This removes what you left for the agent to decide.',
    )
    expect(to('PUT', mode)).toHaveLength(0)
    await inDialog('Switch mode').trigger('click')
    await vi.waitFor(() => expect(to('PUT', mode)).toHaveLength(1))
    expect(to('PUT', mode)[0]?.body).toEqual({ mode: 'full' })
  })

  it('does not ask where every change of the person asks them', async () => {
    const held = settings('limited', { stuck: { value: 'ask', changed: true } }, [
      { tool: 'a/b', value: 'ask' },
    ])
    const { to } = start({
      'GET /api/v1/autonomy': [held, settings('full')],
      [`PUT ${mode}`]: [done],
    })
    const page = await opened()

    await choice(page, 'Mode', 'full').trigger('click')

    await vi.waitFor(() => expect(to('PUT', mode)).toHaveLength(1))
    expect(body.find('[role="dialog"]').exists()).toBe(false)
  })

  it('keeps everything when the person cancels', async () => {
    const { to } = start({ 'GET /api/v1/autonomy': [lose['a tool rule']] })
    const page = await opened()
    await choice(page, 'Mode', 'full').trigger('click')
    await flushPromises()

    await inDialog('Cancel').trigger('click')
    await flushPromises()

    expect(to('PUT', mode)).toHaveLength(0)
    expect(choice(page, 'Mode', 'limited').attributes('aria-checked')).toBe('true')
  })

  it('says in the words about single tools that another mode removes them', async () => {
    start({ 'GET /api/v1/autonomy': [settings()] })
    const page = await opened()

    await unfold(page)

    expect(page.text()).toContain('Choosing another mode removes these rules.')
    expect(page.text()).not.toContain('whatever is set above')
  })
})

describe('autonomy page after other changes', () => {
  it('counts the waiting cards when all changes are undone', async () => {
    const { to } = start({
      'GET /api/v1/autonomy': [settings('full', { send: { value: 'ask', changed: true } })],
      'DELETE /api/v1/autonomy/changes': [done],
    })
    const page = await opened()

    await button(page, 'Undo all changes')!.trigger('click')

    await vi.waitFor(() => expect(to('GET', waiting)).toHaveLength(1))
  })

  it('counts them when the rule of a tool is removed', async () => {
    const { to } = start({
      'GET /api/v1/autonomy': [settings('full', {}, [{ tool: 'a/b', value: 'ask' }])],
      'PUT /api/v1/autonomy/tools': [done],
    })
    const page = await opened()
    await unfold(page)

    await page.get('button[aria-label="Remove the rule of a/b"]').trigger('click')

    await vi.waitFor(() => expect(to('GET', waiting)).toHaveLength(1))
  })

  it('reads again after the first reading failed', async () => {
    start({ 'GET /api/v1/autonomy': [refused('try_again', 503), settings()] })
    const page = await show(AutonomyPage)
    await vi.waitFor(() => expect(button(page, 'Try again')).toBeDefined())

    await button(page, 'Try again')!.trigger('click')

    await vi.waitFor(() => expect(page.find('[role="radio"]').exists()).toBe(true))
    expect(page.find('[role="alert"]').exists()).toBe(false)
  })
})
