import { mountSuspended } from '@nuxt/test-utils/runtime'
import { enableAutoUnmount } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import PeoplePage from '~/pages/people.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json } from '../hubStandIn'

const person = (id: string, name: string, administrator = false) => ({
  id,
  name,
  subject: `subject-of-${id}`,
  access: 'admitted',
  administrator,
  operator: false,
  auditor: false,
  first_seen_at: '2026-12-24T12:00:00Z',
})
const ann = person('ann', 'Ann', true)
const bob = person('bob', 'Bob')

type Routes = Parameters<typeof hubStandIn>[0]

async function hub(role: 'administrator' | 'operator', more: Routes) {
  const standIn = hubStandIn({
    'GET /api/v1/me': [
      json({
        person: { id: 'me', name: 'Me' },
        form_key: 'key-1',
        administrator: role === 'administrator',
        operator: role === 'operator',
        auditor: false,
      }),
    ],
    ...more,
  })
  vi.stubGlobal('fetch', standIn.fetch)
  await useSessionStore().load()
  return standIn
}

enableAutoUnmount(afterEach)
afterEach(() => {
  useSessionStore().$patch({ status: 'unknown', person: null, pagesOf: null })
  useSessionStore().$patch({ administrator: false, operator: false, auditor: false })
  vi.unstubAllGlobals()
})

describe('operators', () => {
  it('are named by an administrator', async () => {
    const standIn = await hub('administrator', {
      'GET /api/v1/people': [json({ people: [ann, bob] })],
      'PUT /api/v1/people/bob/operator': [json({ ...bob, operator: true })],
    })
    const page = await mountSuspended(PeoplePage)
    const make = 'button[aria-label="Make Bob an operator"]'
    await vi.waitFor(() => expect(page.find(make).exists()).toBe(true))
    await page.find(make).trigger('click')
    await vi.waitFor(() =>
      expect(page.find('[role="status"]').text()).toContain('Bob is an operator now'),
    )
    expect(standIn.to('PUT', '/api/v1/people/bob/operator').map((request) => request.body)).toEqual(
      [{ operator: true }],
    )
  })

  it('run the technical side, read the company and name nobody', async () => {
    await hub('operator', { 'GET /api/v1/people': [json({ people: [ann, bob] })] })
    const session = useSessionStore()
    expect(session.operates).toBe(true)
    expect(session.reviews).toBe(true)
    expect(session.administrator).toBe(false)
    const page = await mountSuspended(PeoplePage)
    await vi.waitFor(() => expect(page.findAll('li')).toHaveLength(2))
    expect(page.findAll('li button')).toHaveLength(0)
  })
})
