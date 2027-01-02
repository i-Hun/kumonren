import { mockNuxtImport, mountSuspended } from '@nuxt/test-utils/runtime'
import { afterEach, describe, expect, it, vi } from 'vitest'
import ConnectionsPage from '~/pages/connections.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, refused } from '../hubStandIn'

const { navigate } = vi.hoisted(() => ({ navigate: vi.fn() }))
mockNuxtImport('navigateTo', () => navigate)

const crm = { server: 'crm', description: 'Customers', connected: false, at_sign_in: false }
const mail = { server: 'mail', description: 'Mail', connected: true, at_sign_in: false }
const git = { server: 'git', description: 'Code', connected: true, at_sign_in: true }

/** A hub with these connections, for a person who is signed in. */
function hub(connections: unknown[], begun = json({ address: 'https://login.example/allow' })) {
  const standIn = hubStandIn({
    'GET /api/v1/connections': [json({ connections })],
    'GET /api/v1/sign-ins': [refused('browser_not_set_up', 404)],
    'GET /api/v1/own-tool-servers': [json({ configured: false, allowed: false, hosts: [], servers: [] })],
    'POST /api/v1/connections/crm': [begun],
    'DELETE /api/v1/connections/mail': [json({ connected: false })],
  })
  vi.stubGlobal('fetch', standIn.fetch)
  useSessionStore().formKey = 'key-1'
  return standIn
}

afterEach(() => {
  vi.unstubAllGlobals()
  navigate.mockReset()
})

describe('connections', () => {
  it('sends the person to the provider', async () => {
    const { to } = hub([crm, mail])
    const page = await mountSuspended(ConnectionsPage)
    await vi.waitFor(() => expect(page.text()).toContain('Customers'))

    await page.get('button[aria-label="Connect crm"]').trigger('click')

    await vi.waitFor(() =>
      expect(navigate).toHaveBeenCalledWith('https://login.example/allow', { external: true }),
    )
    const [asked] = to('POST', '/api/v1/connections/crm')
    expect(asked?.headers.get('x-form-key')).toBe('key-1')
  })

  it('takes an account back', async () => {
    const { to } = hub([crm, mail])
    const page = await mountSuspended(ConnectionsPage)
    await vi.waitFor(() => expect(page.text()).toContain('Mail'))

    await page.get('button[aria-label="Disconnect mail"]').trigger('click')

    await vi.waitFor(() => expect(to('DELETE', '/api/v1/connections/mail')).toHaveLength(1))
    // The page asks what is left.
    await vi.waitFor(() => expect(to('GET', '/api/v1/connections')).toHaveLength(2))
  })

  it('lets the person leave out what the next sign-in would connect', async () => {
    hub([crm, { ...git, connected: false }])
    const page = await mountSuspended(ConnectionsPage)
    await vi.waitFor(() => expect(page.text()).toContain('Code'))

    expect(page.text().match(/when you sign in the next time/g)).toHaveLength(1)
    expect(page.find('button[aria-label="Connect git"]').exists()).toBe(true)
    expect(page.find('button[aria-label="Leave out git"]').exists()).toBe(true)
    expect(page.find('button[aria-label="Leave out crm"]').exists()).toBe(false)
  })

  it('says why nobody can connect', async () => {
    hub([crm], refused('no_public_address', 409))
    const page = await mountSuspended(ConnectionsPage)
    await vi.waitFor(() => expect(page.text()).toContain('Customers'))

    await page.get('button[aria-label="Connect crm"]').trigger('click')

    await vi.waitFor(() => expect(page.text()).toContain('does not know its own address'))
    expect(navigate).not.toHaveBeenCalled()
  })

  it('tells how the sign-in ended', async () => {
    hub([mail])
    const page = await mountSuspended(ConnectionsPage, {
      route: '/connections?result=provider_refused',
    })
    await vi.waitFor(() => expect(page.get('[role="alert"]').text()).toContain('did not allow it'))
  })

  it('shows no word of a stranger from the address', async () => {
    hub([mail])
    const page = await mountSuspended(ConnectionsPage, { route: '/connections?result=toString' })
    await vi.waitFor(() => expect(page.text()).toContain('Mail'))
    expect(page.find('[role="alert"]').exists()).toBe(false)
  })
})
