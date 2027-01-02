import { flushPromises } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import AutonomyPage from '~/pages/autonomy.vue'
import { useSessionStore } from '~/stores/session'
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
    'a changed setting': settings(
      'limited',
      { stuck: { value: 'agent', changed: true } },
      [],
      true,
    ),
    'a tool rule': settings('limited', {}, [{ tool: 'a/b', value: 'agent' }], true),
    'a changed setting masked by company policy': settings(
      'limited',
      { final: { value: 'ask', changed: true, locked: 'Set by your company' } },
      [],
      true,
    ),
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
      'This removes “Agent decides” settings and tool rules. “Ask me” settings and rules stay.',
    )
    expect(to('PUT', mode)).toHaveLength(0)
    await inDialog('Switch mode').trigger('click')
    await vi.waitFor(() => expect(to('PUT', mode)).toHaveLength(1))
    expect(to('PUT', mode)[0]?.body).toEqual({ mode: 'full' })
  })

  const asks = { stuck: { value: 'ask', changed: true } }
  const tools = [{ tool: 'a/b', value: 'ask' }]
  const keep = {
    'only Ask me rules': [settings('limited', asks, tools), settings('yolo', asks, tools)],
    'no overrides': [settings('limited'), settings('yolo')],
  }

  it.each(Object.entries(keep))(
    'switches to Yolo without confirmation with %s',
    async (_, reads) => {
      const { to } = start({
        'GET /api/v1/autonomy': reads,
        [`PUT ${mode}`]: [done],
      })
      const page = await opened()

      await choice(page, 'Mode', 'yolo').trigger('click')
      await flushPromises()

      expect(body.find('[role="dialog"]').exists()).toBe(false)
      await vi.waitFor(() =>
        expect(choice(page, 'Mode', 'yolo').attributes('aria-checked')).toBe('true'),
      )
      expect(to('PUT', mode).map((asked) => asked.body)).toEqual([{ mode: 'yolo' }])
    },
  )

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

  it('describes single tool rules without saying that changing mode removes them all', async () => {
    start({ 'GET /api/v1/autonomy': [settings()] })
    const page = await opened()

    await unfold(page)

    expect(page.text()).toContain(
      'A tool named here follows its own rule rather than the settings above, within what your company allows.',
    )
    expect(page.text()).not.toContain('Choosing another mode removes these rules.')
    expect(page.text()).not.toContain('whatever is set above')
  })
})

describe('choosing a mode while a tool rule is being saved', () => {
  const autonomy = '/api/v1/autonomy'
  const tool = 'a/b'
  const initial = settings('limited', {}, [{ tool, value: 'ask' }])
  const permissive = settings('limited', {}, [{ tool, value: 'agent' }], true)

  async function changingTool(next = settings('yolo')) {
    const readback = Promise.withResolvers<Response>()
    const { to } = start({
      [`GET ${autonomy}`]: [initial, () => readback.promise, next],
      [`PUT ${autonomy}/tools`]: [done],
      [`PUT ${mode}`]: [done],
    })
    const page = await opened()
    await unfold(page)
    await choice(page, tool, 'agent').trigger('click')
    await vi.waitFor(() => expect(to('GET', autonomy)).toHaveLength(2))
    expect(to('PUT', `${autonomy}/tools`)[0]?.body).toEqual({ tool, value: 'agent' })
    return { page, readback, modeWrites: () => to('PUT', mode).map((asked) => asked.body) }
  }

  it('asks after reading back the newly permissive rule, before switching', async () => {
    const { page, readback, modeWrites } = await changingTool()

    await choice(page, 'Mode', 'yolo').trigger('click')
    expect(modeWrites()).toEqual([])
    readback.resolve(permissive())

    await flushPromises()
    expect(modeWrites()).toEqual([])
    expect(body.get('[role="dialog"]').text()).toContain('Switch to Yolo?')
    await inDialog('Switch mode').trigger('click')
    await vi.waitFor(() => expect(modeWrites()).toEqual([{ mode: 'yolo' }]))
  })

  it('does not switch after a failed readback until a reload succeeds', async () => {
    const { page, readback, modeWrites } = await changingTool(permissive)

    await choice(page, 'Mode', 'yolo').trigger('click')
    readback.resolve(refused('try_again', 503)())
    await flushPromises()

    expect(modeWrites()).toEqual([])
    expect(body.find('[role="dialog"]').exists()).toBe(false)
    await choice(page, 'Mode', 'yolo').trigger('click')
    await flushPromises()
    expect(modeWrites()).toEqual([])
    expect(body.find('[role="dialog"]').exists()).toBe(false)

    await button(page, 'Try again')!.trigger('click')
    await flushPromises()
    expect(page.find('[role="alert"]').exists()).toBe(false)
    await choice(page, 'Mode', 'yolo').trigger('click')
    await flushPromises()

    expect(modeWrites()).toEqual([])
    expect(body.get('[role="dialog"]').text()).toContain('Switch to Yolo?')
  })

  it('does not apply the queued mode to the next signed-in person', async () => {
    const { page, readback, modeWrites } = await changingTool(settings('full'))

    await choice(page, 'Mode', 'yolo').trigger('click')
    useSessionStore().$patch({ person: { id: 'bob', name: 'Bob' }, formKey: 'key-2' })
    readback.resolve(permissive())

    await vi.waitFor(() =>
      expect(choice(page, 'Mode', 'full').attributes('aria-checked')).toBe('true'),
    )
    expect(modeWrites()).toEqual([])
    expect(body.find('[role="dialog"]').exists()).toBe(false)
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
