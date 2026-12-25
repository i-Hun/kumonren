import { mockNuxtImport, mountSuspended } from '@nuxt/test-utils/runtime'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { NuxtPage } from '#components'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, noAnswer } from '../hubStandIn'

const { navigate } = vi.hoisted(() => ({ navigate: vi.fn() }))
mockNuxtImport('navigateTo', () => navigate)

function hub(...answers: Parameters<typeof hubStandIn>[0][string]) {
  const standIn = hubStandIn({ 'POST /api/v1/login/accounts': answers })
  vi.stubGlobal('fetch', standIn.fetch)
  useSessionStore().formKey = 'key-1'
  return standIn
}

afterEach(() => {
  vi.unstubAllGlobals()
  navigate.mockReset()
})

describe('connecting accounts at sign-in', () => {
  it('opens the provider automatically and lets the person skip it while it loads', async () => {
    const address = 'https://login.example/allow?state=one'
    const { to } = hub(json({ server: 'mail', address }))
    const page = await mountSuspended(NuxtPage, { route: '/accounts' })
    await vi.waitFor(() => expect(page.text()).toContain('Connecting your accounts'))
    await vi.waitFor(() =>
      expect(navigate).toHaveBeenCalledWith(address, { external: true, replace: true }),
    )

    const steps = to('POST', '/api/v1/login/accounts')
    expect(steps).toHaveLength(1)
    expect(steps[0]?.headers.get('x-form-key')).toBe('key-1')
    expect(steps[0]?.body).toBeNull()
    expect(page.get(`a[href="${address}"]`).text()).toBe('mail')
    expect(page.get('a[href="/login/accounts"]').text()).toBe('Go on without it')
  })

  it.each(['/app/', '/', '/app/background'])(
    'finishes at %s, not a query address',
    async (address) => {
      hub(json({ address }))
      await mountSuspended(NuxtPage, { route: '/accounts?address=https://other.example/' })

      await vi.waitFor(() =>
        expect(navigate).toHaveBeenCalledWith(address, { external: true, replace: true }),
      )
    },
  )

  it.each([
    { address: 'https://other.example/' },
    { address: '//other.example/' },
    { server: 'mail', address: 'javascript:alert(1)' },
  ])('rejects an unsafe destination $address', async (step) => {
    hub(json(step))
    const page = await mountSuspended(NuxtPage, { route: '/accounts' })

    await vi.waitFor(() => expect(page.get('[role="alert"]').text()).toContain('address'))
    expect(page.find(`a[href="${step.address}"]`).exists()).toBe(false)
    expect(navigate).not.toHaveBeenCalled()
  })

  it('offers a fresh step when there was no answer', async () => {
    hub(noAnswer)
    const page = await mountSuspended(NuxtPage, { route: '/accounts' })

    await vi.waitFor(() => expect(page.get('[role="alert"]').text()).toContain('No answer'))
    expect(page.get('a[href="/login/accounts"]').text()).toBe('Try again')
    expect(navigate).not.toHaveBeenCalled()
  })
})
