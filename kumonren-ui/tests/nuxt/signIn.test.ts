import { mountSuspended } from '@nuxt/test-utils/runtime'
import { afterEach, describe, expect, it, vi } from 'vitest'
import App from '~/app.vue'
import SignIn from '~/components/SignIn.vue'
import { useSessionStore } from '~/stores/session'
import { keepReturnAddress, takeReturnAddress } from '~/utils/returnAddress'
import { hubStandIn, json, refused } from '../hubStandIn'

function signIn(route: string) {
  useSessionStore().way = {
    kind: 'company',
    path: '/login/company?to=app',
    terminal_path: '/login/terminal',
  }
  return mountSuspended(SignIn, { route })
}

afterEach(() => {
  sessionStorage.clear()
  vi.unstubAllGlobals()
})

describe('returning from company sign-in', () => {
  it('shows a refused sign-in even when the previous session still works', async () => {
    keepReturnAddress('/teams')
    const hub = hubStandIn({
      'GET /api/v1/me': [json({ person: { id: 'ada', name: 'Ada' }, form_key: 'key' })],
      'GET /api/v1/agents': [json({ teams: [], model: 'm', models: ['m'], profile: 'guided' })],
    })
    vi.stubGlobal('fetch', hub.fetch)
    const app = await mountSuspended(App, { route: '/?signin=refused' })

    await vi.waitFor(() => expect(app.text()).toContain('Sign out'))
    expect(app.get('[role="alert"]').isVisible()).toBe(true)
    expect(app.get('[role="alert"]').text()).toBe('Your company did not let you in.')
    expect(takeReturnAddress('/')).toBeNull()
    app.unmount()
  })

  it('keeps the failure and the retry action when the session check returns 503', async () => {
    const hub = hubStandIn({ 'GET /api/v1/me': [refused('try_again', 503)] })
    vi.stubGlobal('fetch', hub.fetch)
    const app = await mountSuspended(App, { route: '/?signin=no_answer' })

    await vi.waitFor(() => expect(app.text()).toContain('Try again'))
    const alerts = app.findAll('[role="alert"]').filter((alert) => alert.isVisible())
    expect(alerts.map((alert) => alert.text())).toContain(
      'Sign-in gives no answer now. Please try again soon.',
    )
    app.unmount()
  })

  it('keeps the original page through a retry and the account steps, then returns once', async () => {
    const address = '/c/one?show=files#answer'
    keepReturnAddress(address)
    const page = await signIn('/?signin=refused')
    await page.get('a[href="/login/company?to=app"]').trigger('click')

    expect(takeReturnAddress('/accounts')).toBeNull()
    expect(takeReturnAddress('/accounts')).toBeNull()
    expect(takeReturnAddress('/')).toBe(address)
    expect(takeReturnAddress('/')).toBeNull()
  })

  it.each(['https://other.example', '//other.example', '/\\other.example', '/\t/other.example'])(
    'rejects an external return address %s',
    (address) => {
      keepReturnAddress(address)
      expect(takeReturnAddress('/')).toBeNull()
    },
  )

  it('does not return to the account step if the session expired there', async () => {
    const page = await signIn('/accounts')
    await page.get('a[href="/login/company?to=app"]').trigger('click')

    expect(takeReturnAddress('/')).toBeNull()
  })

  it('leaves a background grant on its own page and discards an old address', () => {
    keepReturnAddress('/c/one')
    expect(takeReturnAddress('/background')).toBeNull()
    expect(takeReturnAddress('/')).toBeNull()
  })

  it.each([
    ['start_again', 'This sign-in is no longer valid. Please start again.'],
    ['refused', 'Your company did not let you in.'],
    ['disabled', 'An administrator has closed your access.'],
    [
      'waiting',
      'Your request to use Kumonren waits for an administrator. Sign in again after they let you in.',
    ],
    ['no_answer', 'Sign-in gives no answer now. Please try again soon.'],
  ])('explains %s and offers another sign-in', async (reason, message) => {
    const page = await signIn(`/?signin=${reason}`)
    expect(page.get('[role="alert"]').text()).toBe(message)
    expect(page.get('a[href="/login/company?to=app"]').text()).toBe(
      'Sign in with your company account',
    )
  })

  it('offers the token of the installation only at the emergency address', async () => {
    const usual = await signIn('/')
    expect(usual.find('input[name="token"]').exists()).toBe(false)

    const hub = hubStandIn({
      'POST /api/v1/browser-session': [refused('company_sign_in', 409)],
    })
    vi.stubGlobal('fetch', hub.fetch)
    const page = await signIn('/?signin=emergency')
    expect(page.find('a[href="/login/company?to=app"]').exists()).toBe(true)
    await page.get('input[name="token"]').setValue('the-token')
    await page.get('form').trigger('submit')

    await vi.waitFor(() =>
      expect(page.get('[role="alert"]').text()).toContain('Emergency access is off.'),
    )
    expect(hub.to('POST', '/api/v1/browser-session')[0]!.body).toEqual({ token: 'the-token' })
  })

  it.each(['toString', '__proto__', 'refused&signin=disabled', 'untrusted%20words'])(
    'ignores %s instead of displaying query text',
    async (query) => {
      const page = await signIn(`/?signin=${query}`)
      expect(page.find('[role="alert"]').exists()).toBe(false)
      expect(page.text()).not.toContain(decodeURIComponent(query))
    },
  )
})
