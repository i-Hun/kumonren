import { mountSuspended } from '@nuxt/test-utils/runtime'
import { afterEach, describe, expect, it, vi } from 'vitest'
import WebsiteSignIns from '~/components/WebsiteSignIns.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, refused } from '../hubStandIn'

const shop = { address: 'https://shop.example', username: 'ann' }

function hub(routes: Parameters<typeof hubStandIn>[0]) {
  const standIn = hubStandIn(routes)
  vi.stubGlobal('fetch', standIn.fetch)
  useSessionStore().formKey = 'key-1'
  return standIn
}

afterEach(() => vi.unstubAllGlobals())

describe('website sign-ins', () => {
  it('stores a sign-in and forgets the password', async () => {
    const { to } = hub({
      'GET /api/v1/sign-ins': [json({ sign_ins: [] }), json({ sign_ins: [shop] })],
      'POST /api/v1/sign-ins': [json(shop, 201)],
    })
    const section = await mountSuspended(WebsiteSignIns)
    await vi.waitFor(() => expect(section.find('form').exists()).toBe(true))
    const password = section.get('input[type="password"]')
    expect(password.attributes('autocomplete')).toBe('off')

    const [address, username] = section.findAll('input')
    await address!.setValue('https://shop.example/login')
    await username!.setValue('ann')
    await password.setValue('secret')
    await section.get('form').trigger('submit')

    await vi.waitFor(() => expect(section.text()).toContain('https://shop.example'))
    expect(to('POST', '/api/v1/sign-ins')[0]?.body).toEqual({
      address: 'https://shop.example/login',
      username: 'ann',
      password: 'secret',
    })
    expect((password.element as HTMLInputElement).value).toBe('')
  })

  it('deletes a sign-in', async () => {
    const { to } = hub({
      'GET /api/v1/sign-ins': [json({ sign_ins: [shop] }), json({ sign_ins: [] })],
      'DELETE /api/v1/sign-ins': [() => new Response(null, { status: 204 })],
    })
    const section = await mountSuspended(WebsiteSignIns)
    await vi.waitFor(() => expect(section.text()).toContain('ann'))

    await section
      .get('button[aria-label="Delete the sign-in for https://shop.example"]')
      .trigger('click')

    await vi.waitFor(() => expect(to('GET', '/api/v1/sign-ins')).toHaveLength(2))
    expect(to('DELETE', '/api/v1/sign-ins')[0]?.body).toEqual({ address: shop.address })
  })

  it('is hidden where the browser is not set up', async () => {
    const { to } = hub({ 'GET /api/v1/sign-ins': [refused('browser_not_set_up', 404)] })
    const section = await mountSuspended(WebsiteSignIns)
    await vi.waitFor(() => expect(to('GET', '/api/v1/sign-ins')).toHaveLength(1))
    expect(section.text()).toBe('')
  })
})
