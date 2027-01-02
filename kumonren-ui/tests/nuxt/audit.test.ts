import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import SideMenu from '~/components/SideMenu.vue'
import AuditPage from '~/pages/audit.vue'
import { useChatStore } from '~/stores/chat'
import { useConversationsStore } from '~/stores/conversations'
import { useSessionStore } from '~/stores/session'
import { auditQuery, personLabels } from '~/utils/audit'
import { hubStandIn, json, refused } from '../hubStandIn'

const change = {
  id: 7,
  at: '2026-12-24T08:00:00Z',
  actor: 'person/p1',
  on_behalf_of: null,
  action: 'role.changed',
  target: 'team/ops',
  outcome: 'done',
  facts: { role: 'lead', member: 'p2' },
}
const run = {
  ...change,
  id: 6,
  actor: 'engine',
  on_behalf_of: 'p2',
  action: 'turn.opened',
  target: 'session/p2/one',
  facts: {},
}

type Answer = () => Response

async function hub(
  more: Record<string, Answer[]> = {},
  { administrator = true, teams = ['ops'] } = {},
) {
  const standIn = hubStandIn({
    'GET /api/v1/me': [
      json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1', administrator }),
    ],
    'GET /api/v1/teams': [json({ teams, may_create: administrator })],
    'GET /api/v1/audit': [json({ entries: [change, run], next: null })],
    'GET /api/v1/people': [
      json({
        people: [
          { id: 'p1', name: 'Ann (p1)' },
          { id: 'p2', name: 'Bob (p2)' },
        ],
      }),
    ],
    'GET /api/v1/teams/ops/members': [
      json({
        members: [{ id: 'p1', name: 'Ann (p1)', role: 'lead', seen: 1 }],
        candidates: [{ id: 'p2', name: 'Bob (p2)', seen: 0 }],
        history: [],
      }),
    ],
    'GET /api/v1/agents': [json({ teams: [], models: ['m-1'], model: 'm-1' })],
    ...more,
  })
  vi.stubGlobal('fetch', standIn.fetch)
  await useSessionStore().load()
  return { standIn, queries: () => standIn.to('GET', '/api/v1/audit').map((one) => one.query) }
}

async function open(shows = 'role.changed', route = '/audit') {
  const page = await mountSuspended(AuditPage, { route })
  await vi.waitFor(() => expect(page.text()).toContain(shows))
  await flushPromises()
  return page
}

const button = (page: VueWrapper, text: string) =>
  page.findAll('button').find((one) => one.text() === text)

async function submit(page: VueWrapper) {
  await page.get('form').trigger('submit')
  await flushPromises()
}

afterEach(() => {
  useConversationsStore().forget()
  useChatStore().forget()
  vi.unstubAllGlobals()
})

describe('the action log', () => {
  it('says to an administrator who did what, by name', async () => {
    const { standIn, queries } = await hub()
    const page = await open()
    const rows = page.findAll('li').map((row) => row.text())
    expect(rows[0]).toContain('Ann')
    expect(rows[0]).toContain('role.changed')
    expect(rows[0]).toContain('done')
    expect(rows[0]).toContain('team/ops')
    expect(rows[0]).toContain('member=Bob role=lead')
    expect(rows[1]).toContain('The engine')
    expect(rows[1]).toContain('for Bob')
    expect(rows[1]).toContain('session/Bob/one')
    // All of the company, with no filter.
    expect(queries()).toEqual([{}])
    expect(standIn.to('GET', '/api/v1/teams/ops/members')).toHaveLength(0)
    expect(button(page, 'Show older')).toBeUndefined()
  })

  it('asks for what was chosen, and offers the same as a file', async () => {
    const { standIn, queries } = await hub()
    const page = await open()
    await page.get('input[type="text"]').setValue(' role.changed ')
    const [from, to] = page.findAll('input[type="date"]')
    await from!.setValue('2026-12-01')
    await to!.setValue('2026-12-24')
    // The file is of the list, not of fields that were not sent.
    expect(page.get('a[download]').attributes('href')).toBe('/api/v1/audit?format=jsonl')
    await submit(page)
    const query = {
      action: 'role.changed',
      from: new Date('2026-12-01T00:00').toISOString(),
      until: new Date('2026-12-25T00:00').toISOString(),
    }
    expect(queries().at(-1)).toEqual(query)
    const href = page.get('a[download]').attributes('href')!
    const file = new URL(href, 'http://hub.test')
    expect(file.pathname).toBe('/api/v1/audit')
    expect(Object.fromEntries(file.searchParams)).toEqual({ ...query, format: 'jsonl' })
    // The names are read once: each reading is written into the log.
    expect(standIn.to('GET', '/api/v1/people')).toHaveLength(1)
  })

  it('puts the older entries below', async () => {
    const { queries } = await hub({
      'GET /api/v1/audit': [
        json({ entries: [change], next: 7 }),
        json({ entries: [run], next: null }),
      ],
    })
    const page = await open()
    await button(page, 'Show older')!.trigger('click')
    await flushPromises()
    expect(queries().at(-1)).toEqual({ before: '7' })
    expect(page.findAll('li')).toHaveLength(2)
    expect(button(page, 'Show older')).toBeUndefined()
  })

  it('shows a lead their team only, with the names of the team', async () => {
    const { standIn, queries } = await hub({}, { administrator: false })
    const page = await open('for Bob')
    expect(queries()).toEqual([{ team: 'ops' }])
    expect(page.text()).not.toContain('The whole company')
    expect(standIn.to('GET', '/api/v1/people')).toHaveLength(0)
  })

  it('opens on the team that led here', async () => {
    const { queries } = await hub({}, { teams: ['dev', 'ops'] })
    await open('role.changed', '/audit?team=ops')
    expect(queries()).toEqual([{ team: 'ops' }])
  })

  it('asks for nothing when the person leads no team', async () => {
    const { queries } = await hub({}, { administrator: false, teams: [] })
    const page = await open(
      'Only an administrator, an operator, an auditor and a lead of a team read the action log.',
    )
    expect(queries()).toEqual([])
    expect(page.find('form').exists()).toBe(false)
  })

  it('takes the list away when the hub refuses the next choice', async () => {
    await hub({
      'GET /api/v1/audit': [
        json({ entries: [change], next: null }),
        refused('invalid_action', 422),
      ],
    })
    const page = await open()
    await submit(page)
    expect(page.get('[role="alert"]').text()).toBe('The field "action" is not valid.')
    expect(page.findAll('li')).toHaveLength(0)
    expect(page.find('a[download]').exists()).toBe(false)
  })

  it('says who by id when the names cannot be read', async () => {
    await hub({ 'GET /api/v1/people': [refused('try_again', 503)] })
    const page = await open('for p2')
    expect(page.get('[role="alert"]').text()).toContain('The names could not be read.')
  })

  it('is in the menu of an administrator only', async () => {
    await hub()
    const menu = await mountSuspended(SideMenu)
    expect(menu.find('a[href="/app/audit"]').text()).toBe('Action log')
    menu.unmount()

    await hub({}, { administrator: false })
    const lead = await mountSuspended(SideMenu)
    expect(lead.find('a[href="/app/audit"]').exists()).toBe(false)
  })
})

describe('what the log is asked', () => {
  it('is nothing for empty fields', () => {
    expect(auditQuery({ team: '', person: '', action: '', from: '', to: '' })).toEqual({})
  })

  it('ends after the last day, also at the end of a month', () => {
    const choice = { team: 'ops', person: 'p2', action: '', from: '', to: '2026-12-31' }
    expect(auditQuery(choice)).toEqual({
      team: 'ops',
      person: 'p2',
      until: new Date('2027-01-01T00:00').toISOString(),
    })
  })

  it('keeps the short ids from access labels only for namesakes in the log', () => {
    const labels = personLabels(
      new Map([
        ['12345678aa', 'Ann (12345678)'],
        ['87654321bb', 'ANN (87654321)'],
        ['abcdef1234', 'Bob (Sales) (abcdef12)'],
      ]),
    )
    expect([...labels.values()]).toEqual(['Ann (12345678)', 'ANN (87654321)', 'Bob (Sales)'])
  })
})
