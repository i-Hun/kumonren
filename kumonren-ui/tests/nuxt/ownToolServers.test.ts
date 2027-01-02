import { mountSuspended } from '@nuxt/test-utils/runtime'
import { afterEach, describe, expect, it, vi } from 'vitest'
import OwnToolServers from '~/components/OwnToolServers.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json } from '../hubStandIn'

const notes = { name: 'notes-1a2b3c', url: 'https://notes.example/mcp', on: true }

/** A hub with these servers of the person, who is signed in. */
function hub(servers: unknown[], added = json({ name: notes.name }), allowed = true) {
  const standIn = hubStandIn({
    'GET /api/v1/own-tool-servers': [json({ configured: true, allowed, hosts: ['notes.example'], servers })],
    'PUT /api/v1/own-tool-servers/notes': [added],
    'PUT /api/v1/own-tool-servers/notes-1a2b3c/on': [json({ on: false })],
  })
  vi.stubGlobal('fetch', standIn.fetch)
  useSessionStore().formKey = 'key-1'
  return standIn
}

afterEach(() => vi.unstubAllGlobals())

async function fill(page: Awaited<ReturnType<typeof mountSuspended>>) {
  await vi.waitFor(() => expect(page.find('form').exists()).toBe(true))
  const [name, url] = page.findAll('input')
  await name!.setValue('notes')
  await url!.setValue('https://notes.example/mcp')
  await page.get('form').trigger('submit')
}

describe('own tool servers', () => {
  it('adds a server by its address and asks what there is now', async () => {
    const { to } = hub([])
    const page = await mountSuspended(OwnToolServers)

    await fill(page)

    await vi.waitFor(() => expect(to('GET', '/api/v1/own-tool-servers')).toHaveLength(2))
    const [asked] = to('PUT', '/api/v1/own-tool-servers/notes')
    expect(asked?.body).toEqual({ url: 'https://notes.example/mcp' })
  })

  it('says which hosts are listed, also when the address is at none', async () => {
    hub([], json({ error: 'invalid_url' }, 422))
    const page = await mountSuspended(OwnToolServers)

    await fill(page)

    await vi.waitFor(() => expect(page.text()).toContain('at a host that your administrator listed'))
    expect(page.text()).toContain('notes.example')
  })

  it('switches a server off', async () => {
    const { to } = hub([notes])
    const page = await mountSuspended(OwnToolServers)
    await vi.waitFor(() => expect(page.text()).toContain(notes.url))

    await page.get(`button[aria-label="Switch off ${notes.name}"]`).trigger('click')

    await vi.waitFor(() =>
      expect(to('PUT', `/api/v1/own-tool-servers/${notes.name}/on`)).toHaveLength(1),
    )
  })

  it('offers no form where only an administrator adds', async () => {
    hub([notes], undefined, false)
    const page = await mountSuspended(OwnToolServers)
    await vi.waitFor(() => expect(page.text()).toContain(notes.url))

    expect(page.find('form').exists()).toBe(false)
  })
})
