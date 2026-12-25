import { mountSuspended } from '@nuxt/test-utils/runtime'
import { afterEach, describe, expect, it } from 'vitest'
import SignIn from '~/components/SignIn.vue'
import { useSessionStore } from '~/stores/session'
import { keepReturnAddress, takeReturnAddress } from '~/utils/returnAddress'

function signIn(route: string) {
  useSessionStore().way = { kind: 'company', path: '/login/company?to=app' }
  return mountSuspended(SignIn, { route })
}

afterEach(() => sessionStorage.clear())

describe('returning from company sign-in', () => {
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
    ['no_answer', 'Sign-in gives no answer now. Please try again soon.'],
  ])('explains %s and offers another sign-in', async (reason, message) => {
    const page = await signIn(`/?signin=${reason}`)
    expect(page.get('[role="alert"]').text()).toBe(message)
    expect(page.get('a[href="/login/company?to=app"]').text()).toBe(
      'Sign in with your company account',
    )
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
