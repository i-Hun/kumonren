import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import SideMenu from '~/components/SideMenu.vue'
import WikiPage from '~/pages/wiki/[id].vue'
import WikiList from '~/pages/wiki/index.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, refused } from '../hubStandIn'

const settings = (installed: boolean) =>
  json({
    installation: { enabled: installed, may_change: false },
    personal: { enabled: installed, may_change: true },
    teams: [{ team: 'ops', enabled: installed, may_change: false }],
  })
const page = {
  id: 'wiki-1',
  team: null,
  kind: 'project',
  agent: '',
  title: 'Release plan',
  version: 1,
  confirmed_at: '2027-01-04T05:00:00Z',
}

/** A hub with these switches, where Ann is signed in. */
async function hub(read: () => Response, person: string) {
  const standIn = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: person, name: 'Ann' }, form_key: 'key-1' })],
    'GET /api/v1/agents': [json({ teams: ['ops'], models: ['m-1'], model: 'm-1' })],
    'GET /api/v1/sessions': [json({ conversations: [] })],
    'GET /api/v1/spend': [json({})],
    'GET /api/v1/wiki/settings': [read],
    'GET /api/v1/wiki/pages': [json({ pages: [page] })],
    'GET /api/v1/wiki/pages/wiki-2': [refused('unknown_page', 404)],
  })
  vi.stubGlobal('fetch', standIn.fetch)
  await useSessionStore().load()
  return standIn
}

afterEach(() => vi.unstubAllGlobals())

describe('the wiki', () => {
  it('has no section in the menu while it is off', async () => {
    const standIn = await hub(settings(false), 'p1')
    const menu = await mountSuspended(SideMenu)
    await vi.waitFor(() => expect(standIn.to('GET', '/api/v1/wiki/settings')).not.toHaveLength(0))
    await flushPromises()

    expect(menu.find('a[href="/app/wiki"]').exists()).toBe(false)
    menu.unmount()
  })

  it('has its section once it is on', async () => {
    await hub(settings(true), 'p2')
    const menu = await mountSuspended(SideMenu)

    await vi.waitFor(() => expect(menu.find('a[href="/app/wiki"]').exists()).toBe(true))
    menu.unmount()
  })

  it('lists the own pages, searches them and changes to a team', async () => {
    const standIn = await hub(settings(true), 'p3')
    const list = await mountSuspended(WikiList)
    await vi.waitFor(() => expect(list.text()).toContain('Release plan'))

    await list.find('input[type="search"]').setValue('plan')
    await list.find('input[type="search"]').trigger('submit')
    await flushPromises()
    list.findComponent({ name: 'UTabs' }).vm.$emit('update:modelValue', 'ops')
    await flushPromises()

    const asked = () => standIn.to('GET', '/api/v1/wiki/pages').map((one) => one.query)
    await vi.waitFor(() => expect(asked().at(-1)).toEqual({ team: 'ops' }))
    expect(asked()).toContainEqual({ q: 'plan' })
    list.unmount()
  })

  it('shows nothing of a page of a colleague at its direct link', async () => {
    await hub(settings(true), 'p4')
    const opened = await mountSuspended(WikiPage, { route: '/wiki/wiki-2' })

    await vi.waitFor(() =>
      expect(opened.text()).toContain('There is no such page, or it is not for you.'),
    )
    expect(opened.text()).not.toContain('Source:')
    expect(opened.text()).not.toContain('Edit')
    opened.unmount()
  })
})
