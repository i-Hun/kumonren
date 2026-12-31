import { mountSuspended } from '@nuxt/test-utils/runtime'
import { enableAutoUnmount, type VueWrapper } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import SideMenu from '~/components/SideMenu.vue'
import ApprovalsPage from '~/pages/approvals.vue'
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
const ada = { ...person('ada', 'Ada'), access: 'waiting' }

type Routes = Parameters<typeof hubStandIn>[0]

async function hub(role: 'administrator' | 'auditor', more: Routes) {
  const standIn = hubStandIn({
    'GET /api/v1/me': [
      json({
        person: { id: 'me', name: 'Me' },
        form_key: 'key-1',
        administrator: role === 'administrator',
        auditor: role === 'auditor',
      }),
    ],
    ...more,
  })
  vi.stubGlobal('fetch', standIn.fetch)
  await useSessionStore().load()
  return standIn
}

const named = (page: VueWrapper, name: string) => page.find(`button[aria-label="${name}"]`)

enableAutoUnmount(afterEach)
afterEach(() => {
  useSessionStore().$patch({ status: 'unknown', person: null, pagesOf: null })
  useSessionStore().$patch({ administrator: false, operator: false, auditor: false })
  vi.unstubAllGlobals()
})

describe('auditors', () => {
  it('are named by an administrator, who takes the role away again', async () => {
    const standIn = await hub('administrator', {
      'GET /api/v1/people': [json({ people: [ann, bob] })],
      'PUT /api/v1/people/bob/auditor': [json({ ...bob, auditor: true }), json(bob)],
    })
    const page = await mountSuspended(PeoplePage)
    await vi.waitFor(() => expect(named(page, 'Make Bob an auditor').exists()).toBe(true))
    // An administrator reads everything already.
    expect(named(page, 'Make Ann an auditor').exists()).toBe(false)

    await named(page, 'Make Bob an auditor').trigger('click')
    await vi.waitFor(() =>
      expect(page.find('[role="status"]').text()).toContain('Bob is an auditor now'),
    )
    await named(page, 'Remove the auditor role of Bob').trigger('click')
    await vi.waitFor(() => expect(named(page, 'Make Bob an auditor').exists()).toBe(true))
    expect(standIn.to('PUT', '/api/v1/people/bob/auditor').map((request) => request.body)).toEqual([
      { auditor: true },
      { auditor: false },
    ])
  })

  it('see the people without a way to change anything', async () => {
    await hub('auditor', { 'GET /api/v1/people': [json({ people: [ada, ann, bob] })] })
    const page = await mountSuspended(PeoplePage)
    await vi.waitFor(() => expect(page.findAll('li')).toHaveLength(3))
    expect(page.findAll('li button')).toHaveLength(0)
  })

  it('see the approval rules without a way to change them', async () => {
    await hub('auditor', {
      'GET /api/v1/approvals': [json({ approvals: [] })],
      'GET /api/v1/approval-rules': [
        json({
          rules: [{ tool: 'crm/drop', approvers: [{ id: 'bob', name: 'Bob' }] }],
          people: [],
        }),
      ],
    })
    const page = await mountSuspended(ApprovalsPage)
    await vi.waitFor(() => expect(page.text()).toContain('crm/drop'))
    expect(page.findAll('form')).toHaveLength(0)
    expect(page.findAll('li button')).toHaveLength(0)
  })

  it('find the pages of the company in the menu', async () => {
    await hub('auditor', {})
    const menu = await mountSuspended(SideMenu)
    const links = menu.findAll('a').map((link) => link.attributes('href'))
    for (const to of ['/people', '/audit', '/mcp-servers', '/approvals'])
      expect(links.some((link) => link?.endsWith(to))).toBe(true)
    for (const to of ['/setup', '/providers'])
      expect(links.some((link) => link?.endsWith(to))).toBe(false)
  })
})
