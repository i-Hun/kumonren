import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import AutonomyPick from '~/components/AutonomyPick.vue'
import { json, refused } from '../hubStandIn'
import { body, button, cleanUp, done, mounted, settings, show, start } from '../autonomyHub'

afterEach(cleanUp)

describe('autonomy of a conversation', () => {
  const one = '/api/v1/sessions/one/autonomy'
  const changed = settings('limited', { stuck: { value: 'agent', changed: true } })
  const trigger = (shown: VueWrapper) => shown.get('button[aria-haspopup="menu"]')
  async function open(shown: VueWrapper) {
    await trigger(shown).trigger('click')
    await flushPromises()
  }
  const item = (text: string) =>
    body.findAll('[role^="menuitem"]').find((found) => found.text().startsWith(text))!

  it('follows the settings until the person chooses a mode here', async () => {
    const { to } = start({
      'GET /api/v1/autonomy': [changed],
      [`GET ${one}`]: [
        json({ mode: null, choices: ['limited', 'full', 'yolo', 'ask'] }),
        json({ mode: null, choices: ['limited', 'full', 'yolo', 'ask'] }),
        json({ mode: 'full', choices: ['limited', 'full', 'yolo', 'ask'] }),
      ],
      [`PUT ${one}`]: [done],
    })
    const shown = await show(AutonomyPick, { props: { name: 'one' } })
    await vi.waitFor(() => expect(trigger(shown).text()).toBe('Limited, 1 change'))

    await open(shown)
    expect(item('As in your settings').text()).toContain('Limited, 1 change')
    expect(item('As in your settings').attributes('aria-checked')).toBe('true')
    expect(body.text()).toContain('Only here and for the cards made here.')
    await item('Full').trigger('click')

    await vi.waitFor(() => expect(trigger(shown).text()).toBe('Full'))
    const [asked] = to('PUT', one)
    expect(asked?.body).toEqual({ mode: 'full' })
    expect(asked?.headers.get('x-form-key')).toBe('key-1')
  })

  it('goes back to the settings with null', async () => {
    const { to } = start({
      'GET /api/v1/autonomy': [settings()],
      [`GET ${one}`]: [json({ mode: 'ask', choices: ['limited', 'full', 'yolo', 'ask'] })],
      [`PUT ${one}`]: [done],
    })
    const shown = await show(AutonomyPick, { props: { name: 'one' } })
    await vi.waitFor(() => expect(trigger(shown).text()).toBe('Ask me about everything'))

    await open(shown)
    await item('As in your settings').trigger('click')

    await vi.waitFor(() => expect(to('PUT', one)).toHaveLength(1))
    expect(to('PUT', one)[0]?.body).toEqual({ mode: null })
  })

  it('reads the mode again when a turn ends, which the words in it may set', async () => {
    start({
      'GET /api/v1/autonomy': [settings()],
      [`GET ${one}`]: [
        json({ mode: null, choices: ['limited', 'full', 'yolo', 'ask'] }),
        json({ mode: 'ask', choices: ['limited', 'full', 'yolo', 'ask'] }),
      ],
    })
    const shown = await mountSuspended(AutonomyPick, {
      attachTo: document.body,
      props: { name: 'one', turn: 'running' },
    })
    mounted.push(shown)
    await vi.waitFor(() => expect(trigger(shown).text()).toBe('Limited'))

    await shown.setProps({ turn: 'done' })

    await vi.waitFor(() => expect(trigger(shown).text()).toBe('Ask me about everything'))
  })

  it('offers to read again when the mode was not read', async () => {
    start({
      'GET /api/v1/autonomy': [settings()],
      [`GET ${one}`]: [
        refused('try_again', 503),
        json({ mode: null, choices: ['limited', 'full', 'yolo', 'ask'] }),
      ],
    })
    const shown = await show(AutonomyPick, { props: { name: 'one' } })
    await vi.waitFor(() => expect(shown.text()).toContain('Autonomy not read'))

    await button(shown, 'Autonomy not read')!.trigger('click')

    await vi.waitFor(() => expect(trigger(shown).text()).toBe('Limited'))
  })

  it('says that the choice holds here, not on the fine tuning page', async () => {
    start({ 'GET /api/v1/autonomy': [settings()] })
    const shown = await show(AutonomyPick, { props: { name: 'one' } })
    await vi.waitFor(() => expect(trigger(shown).text()).toBe('Limited'))

    await open(shown)

    expect(body.text()).toContain('Only here and for the cards made here.')
    expect(item('Fine tuning').text()).not.toContain('Only here')
  })

  it('offers in the run of a card only what has an effect there, and says why', async () => {
    const { to } = start({
      'GET /api/v1/autonomy': [settings()],
      [`GET ${one}`]: [json({ mode: null, choices: ['ask'] })],
      [`PUT ${one}`]: [done],
    })
    const shown = await show(AutonomyPick, { props: { name: 'one' } })
    await vi.waitFor(() => expect(trigger(shown).text()).toBe('As where the card was made'))

    await open(shown)

    expect(body.text()).toContain('The conversation that made this card decides.')
    expect(body.findAll('[role="menuitemcheckbox"]')).toHaveLength(2)
    expect(body.text()).not.toContain('Full')
    await item('Ask me about everything').trigger('click')
    await vi.waitFor(() => expect(to('PUT', one)).toHaveLength(1))
    expect(to('PUT', one)[0]?.body).toEqual({ mode: 'ask' })
  })

  it('has no choice where the hub offers none', async () => {
    const { to } = start({
      'GET /api/v1/autonomy': [settings()],
      [`GET ${one}`]: [json({ mode: null, choices: [] })],
    })
    const shown = await show(AutonomyPick, { props: { name: 'one' } })
    await vi.waitFor(() => expect(to('GET', one)).toHaveLength(1))
    await flushPromises()

    expect(shown.find('button').exists()).toBe(false)
  })
})
