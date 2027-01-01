import { mountSuspended } from '@nuxt/test-utils/runtime'
import { enableAutoUnmount, flushPromises } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import MachinesPage from '~/pages/machines.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, refused } from '../hubStandIn'

const laptop = { id: 'm1', name: 'Laptop', seen_at: '2027-01-01T09:30:00Z' }
const old = { id: 'm2', name: '', seen_at: null }
const nothing = () => new Response(null, { status: 204 })

async function hub(lists: object[][], revoked = nothing) {
  const standIn = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1' })],
    'GET /api/v1/machines': lists.map((machines) => json({ machines })),
    'POST /api/v1/machines': [json({ id: 'm3', credential: 'machine_once' })],
    'DELETE /api/v1/machines/m1': [revoked],
  })
  vi.stubGlobal('fetch', standIn.fetch)
  await useSessionStore().load()
  return () => standIn.asked.filter((one) => one.method !== 'GET')
}

async function open() {
  const page = await mountSuspended(MachinesPage)
  await flushPromises()
  const press = async (text: string) => {
    const button = page.findAll('button').find((one) => one.text() === text)
    if (!button) throw new Error(`no button ${text}`)
    await button.trigger('click')
    await flushPromises()
  }
  return { page, press }
}

enableAutoUnmount(afterEach)
afterEach(() => vi.unstubAllGlobals())

describe('machines', () => {
  it('revokes a machine only after a confirmation', async () => {
    const asked = await hub([[laptop, old], [old]])
    const { page, press } = await open()
    expect(page.text()).toContain('Machine without a name')
    expect(page.text()).toMatch(/Last seen .*2027/)
    expect(page.text()).toContain('Has not connected yet')
    await press('Revoke')
    expect(asked()).toEqual([])
    await press('Revoke for good')
    expect(asked()).toMatchObject([{ method: 'DELETE', path: '/api/v1/machines/m1' }])
    expect(asked()[0]?.headers.get('x-form-key')).toBe('key-1')
    expect(page.text()).not.toContain('Laptop')
  })

  it('says when the machine was not revoked', async () => {
    await hub([[laptop]], refused('try_again', 503))
    const { page, press } = await open()
    await press('Revoke')
    await press('Revoke for good')
    expect(page.find('[role="alert"]').exists()).toBe(true)
    expect(page.text()).toContain('Laptop')
  })

  it('shows a new credential once with the command that installs the service', async () => {
    const asked = await hub([[], [laptop]])
    const { page } = await open()
    expect(page.text()).toContain('No machine is registered.')
    await page.find('form input').setValue(' Laptop ')
    await page.find('form').trigger('submit')
    await flushPromises()
    expect(asked()).toMatchObject([{ method: 'POST', body: { name: 'Laptop' } }])
    const shown = page.find('input[readonly]').element as HTMLInputElement
    expect(shown.value).toBe('machine_once')
    expect(page.text()).toContain(
      `kumonren-cli machine install ${window.location.origin} < credential`,
    )
    expect(page.text()).not.toContain('machine_once')
  })
})
