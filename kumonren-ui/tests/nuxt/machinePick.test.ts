import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import MachinePick from '~/components/MachinePick.vue'
import { dateTime } from '~/utils/dateTime'
import { body, button, cleanUp, done, show, start } from '../autonomyHub'
import { json, refused } from '../hubStandIn'

afterEach(cleanUp)

describe('the machine of a conversation', () => {
  const one = '/api/v1/sessions/one/machine'
  const all = 'GET /api/v1/machines'
  const seen = '2027-01-01T09:30:00Z'
  const laptop = { id: 'm1', name: 'Laptop', seen_at: seen }
  const old = { id: 'm2', name: '', seen_at: null }
  const pick = () => show(MachinePick, { props: { name: 'one' } })
  const trigger = (shown: VueWrapper) => shown.get('button[aria-haspopup="menu"]')
  async function open(shown: VueWrapper) {
    await trigger(shown).trigger('click')
    await flushPromises()
  }
  const item = (text: string) =>
    body.findAll('[role^="menuitem"]').find((found) => found.text().startsWith(text))!

  it('is not there without a machine', async () => {
    const { asked } = start({ [all]: [json({ machines: [] })] })
    const shown = await pick()
    expect(shown.find('button').exists()).toBe(false)
    expect(asked).toHaveLength(1)
  })

  it('is not there in a conversation that cannot have one', async () => {
    const { to } = start({
      [all]: [json({ machines: [laptop] })],
      [`GET ${one}`]: [refused('unknown_session', 404)],
    })
    const shown = await pick()
    await vi.waitFor(() => expect(to('GET', one)).toHaveLength(1))
    await flushPromises()
    expect(shown.find('button').exists()).toBe(false)
  })

  it('shows when each machine was seen and chooses one', async () => {
    const { to } = start({
      [all]: [json({ machines: [old, laptop] })],
      [`GET ${one}`]: [...Array(3).fill(json({ id: '' })), json({ id: 'm1' })],
      [`PUT ${one}`]: [done],
    })
    const shown = await pick()
    await vi.waitFor(() => expect(trigger(shown).text()).toBe('No machine'))

    await open(shown)
    expect(item('No machine').attributes('aria-checked')).toBe('true')
    expect(item('Machine without a name').text()).toContain('Has not connected yet')
    expect(item('Laptop').text()).toContain(`Last seen ${dateTime(seen)}`)
    // Nothing to change.
    await item('No machine').trigger('click')
    await flushPromises()
    expect(to('PUT', one)).toHaveLength(0)

    await open(shown)
    await item('Laptop').trigger('click')
    await vi.waitFor(() => expect(trigger(shown).text()).toBe('Laptop'))
    const [asked] = to('PUT', one)
    expect(asked?.body).toEqual({ id: 'm1' })
    expect(asked?.headers.get('x-form-key')).toBe('key-1')
    expect(trigger(shown).attributes('aria-label')).toBe('Machine in this conversation: Laptop')
  })

  it('takes the machine away again with an empty id', async () => {
    const { to } = start({
      [all]: [json({ machines: [laptop] })],
      [`GET ${one}`]: [json({ id: 'm1' })],
      [`PUT ${one}`]: [done],
    })
    const shown = await pick()
    await vi.waitFor(() => expect(trigger(shown).text()).toBe('Laptop'))
    await open(shown)
    await item('No machine').trigger('click')
    await vi.waitFor(() => expect(to('PUT', one)[0]?.body).toEqual({ id: '' }))
  })

  it('offers to read again when the choice was not read', async () => {
    start({
      [all]: [json({ machines: [laptop] })],
      [`GET ${one}`]: [refused('try_again', 503), json({ id: 'm1' })],
    })
    const shown = await pick()
    await vi.waitFor(() => expect(shown.text()).toContain('Machines not read'))
    await button(shown, 'Machines not read')!.trigger('click')
    await vi.waitFor(() => expect(trigger(shown).text()).toBe('Laptop'))
  })
})
