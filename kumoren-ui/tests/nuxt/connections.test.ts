import { mockNuxtImport, mountSuspended } from '@nuxt/test-utils/runtime'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { clearNuxtState } from '#imports'
import ConnectionsPage from '~/pages/connections.vue'

const { navigate } = vi.hoisted(() => ({ navigate: vi.fn() }))
mockNuxtImport('navigateTo', () => navigate)

const crm = { server: 'crm', description: 'Customers', connected: false }
const mail = { server: 'mail', description: 'Mail', connected: true }

/** A hub with these connections. It keeps every change that it was asked for. */
function hub(connections: unknown[], status = 200): string[] {
  const changes: string[] = []
  vi.stubGlobal('fetch', async (request: Request) => {
    const { method } = request
    const { pathname } = new URL(request.url)
    if (method !== 'GET') {
      changes.push(`${method} ${pathname} ${request.headers.get('x-form-key')}`)
    }
    const answers: Record<string, unknown> = {
      'GET /api/v1/me': { person: { id: 'p1', name: 'Ann' }, form_key: 'key-1' },
      'GET /api/v1/connections': { connections },
      'POST /api/v1/connections/crm':
        status === 200
          ? { address: 'https://login.example/allow' }
          : { error: 'no_public_address' },
      'DELETE /api/v1/connections/mail': { connected: false },
    }
    return new Response(JSON.stringify(answers[`${method} ${pathname}`]), {
      status: method === 'POST' ? status : 200,
      headers: { 'content-type': 'application/json' },
    })
  })
  return changes
}

afterEach(() => {
  vi.unstubAllGlobals()
  navigate.mockReset()
  clearNuxtState()
})

describe('connections', () => {
  it('sends the person to the provider', async () => {
    const changes = hub([crm, mail])
    const page = await mountSuspended(ConnectionsPage)
    await vi.waitFor(() => expect(page.text()).toContain('Customers'))

    await page.get('button[aria-label="Connect crm"]').trigger('click')

    await vi.waitFor(() =>
      expect(navigate).toHaveBeenCalledWith('https://login.example/allow', { external: true }),
    )
    expect(changes).toEqual(['POST /api/v1/connections/crm key-1'])
  })

  it('takes an account back', async () => {
    const changes = hub([crm, mail])
    const page = await mountSuspended(ConnectionsPage)
    await vi.waitFor(() => expect(page.text()).toContain('Mail'))

    await page.get('button[aria-label="Disconnect mail"]').trigger('click')

    await vi.waitFor(() => expect(changes).toEqual(['DELETE /api/v1/connections/mail key-1']))
  })

  it('says why nobody can connect', async () => {
    hub([crm], 409)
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
