import { mountSuspended } from '@nuxt/test-utils/runtime'
import { afterEach, expect, it, vi } from 'vitest'
import TeamHome from '~/pages/teams/[team]/index.vue'
import TeamMembers from '~/pages/teams/[team]/members.vue'
import { hubStandIn, json, refused } from '../hubStandIn'

const profile = { slug: 'ops', name: 'Operations & Research', mark: 'compass', may_edit: false }
const endpoint = '/api/v1/teams/ops/profile'

function hub(answer: () => Response) {
  const standIn = hubStandIn({ [`GET ${endpoint}`]: [answer] })
  vi.stubGlobal('fetch', standIn.fetch)
  return standIn
}

afterEach(() => vi.unstubAllGlobals())

it('opens the named team directory with links to that team, not its roster', async () => {
  const standIn = hub(json(profile))
  const page = await mountSuspended(TeamHome, { route: '/teams/ops' })
  await vi.waitFor(() => expect(page.get('h1').text()).toBe(profile.name))
  for (const destination of [
    'conversations',
    'board',
    'agents',
    'skills',
    'wiki',
    'schedules',
    'spend',
  ]) {
    expect(page.get(`a[href$="/teams/ops/${destination}"]`).text()).not.toBe('')
  }
  expect(standIn.to('GET', '/api/v1/teams/ops/members')).toHaveLength(0)
})

it('saves a lead’s display name and keeps the stable address', async () => {
  const lead = { ...profile, may_edit: true }
  const name = 'Operations West'
  const standIn = hubStandIn({
    [`GET ${endpoint.replace('profile', 'members')}`]: [
      json({ members: [], candidates: [], history: [] }),
    ],
    [`PUT ${endpoint}`]: [json({ ...lead, name })],
    'GET /api/v1/team-profiles': [json({ teams: [lead] }), json({ teams: [{ ...lead, name }] })],
  })
  vi.stubGlobal('fetch', standIn.fetch)
  const page = await mountSuspended(TeamMembers, { route: '/teams/ops/members' })
  await vi.waitFor(() => expect(page.get('input[aria-label="Team name"]').isVisible()).toBe(true))
  await page.get('input[aria-label="Team name"]').setValue(name)
  await page.get('input[aria-label="Team name"]').trigger('submit')
  await vi.waitFor(() => expect(page.text()).toContain('Team settings saved.'))
  expect(standIn.to('PUT', endpoint)[0]?.body).toEqual({ name, mark: lead.mark })
  expect(page.find('a[href$="/teams/ops"]').exists()).toBe(true)
})

it('does not show a team directory after the hub refuses membership', async () => {
  hub(refused('unknown_team', 404))
  const page = await mountSuspended(TeamHome, { route: '/teams/ops' })
  await vi.waitFor(() =>
    expect(page.get('[role="alert"]').text()).toContain('There is no such team'),
  )
  expect(page.find('a[href$="/teams/ops/conversations"]').exists()).toBe(false)
})
