import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import App from '~/app.vue'
import TeamHome from '~/pages/teams/[team]/index.vue'
import TeamMembers from '~/pages/teams/[team]/members.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, page, refused } from '../hubStandIn'

const profile = { slug: 'ops', name: 'Operations & Research', mark: 'compass', may_edit: false }
const endpoint = '/api/v1/teams/ops/profile'
const members = '/api/v1/teams/ops/members'
const roster = { members: [], candidates: [], history: [] }
const web = { ...profile, slug: 'web', name: 'Web platform' }
const administrator = json({ person: { id: 'admin', name: 'Admin' }, administrator: true })

function hub(answer: () => Response, routes: Parameters<typeof hubStandIn>[0] = {}) {
  const standIn = hubStandIn({ [`GET ${endpoint}`]: [answer], ...routes })
  vi.stubGlobal('fetch', standIn.fetch)
  return standIn
}

afterEach(() => {
  localStorage.clear()
  vi.unstubAllGlobals()
})

it('opens the named team directory with links to that team, not its roster', async () => {
  const standIn = hub(json(profile))
  const page = await mountSuspended(TeamHome, { route: '/teams/ops' })
  await vi.waitFor(() => expect(page.get('h1').text()).toBe(profile.name))
  for (const destination of ['conversations', 'board', 'agents', 'skills', 'schedules']) {
    expect(page.get(`a[href$="/teams/ops/${destination}"]`).text()).not.toBe('')
  }
  expect(standIn.to('GET', members)).toHaveLength(0)
  page.unmount()
})

it.each([
  { installation: true, mayChangeInstallation: false, wiki: true, spend: true, switches: false },
  { installation: true, mayChangeInstallation: false, wiki: false, spend: true, switches: true },
  { installation: false, mayChangeInstallation: true, wiki: false, spend: true, switches: true },
  {
    installation: undefined,
    mayChangeInstallation: false,
    wiki: false,
    spend: false,
    switches: false,
  },
])('shows the same authorized destinations on the home and menu: %o', async (choice) => {
  const enabled = choice.installation
  hub(json(profile), {
    'GET /api/v1/me': [json({ person: { id: 'reader', name: 'Reader' }, form_key: 'key' })],
    'GET /api/v1/team-profiles': [json({ teams: [profile, web] })],
    'GET /api/v1/teams/web/profile': [json(web)],
    'GET /api/v1/agents': [json({ teams: ['ops', 'web'], models: [] })],
    'GET /api/v1/sessions': [page([])],
    'GET /api/v1/wiki/pages': [json({ pages: [] })],
    'GET /api/v1/wiki/sharing': [json({ teams: [], links: [] })],
    'GET /api/v1/spend': [
      choice.spend ? json({ warnings: [], teams: ['ops'] }) : refused('try_again', 503),
    ],
    'GET /api/v1/wiki/settings': [
      enabled === undefined
        ? refused('try_again', 503)
        : json({
            installation: { enabled, may_change: choice.mayChangeInstallation },
            personal: { enabled: true, may_change: true },
            teams: [
              { team: 'ops', enabled: choice.wiki || !enabled, may_change: !choice.wiki },
              { team: 'web', enabled: false, may_change: false },
            ],
          }),
    ],
  })
  useSessionStore().$patch({ status: 'unknown', person: null, pagesOf: null })
  const app = await mountSuspended(App, { route: '/teams/ops', attachTo: document.body })
  const router = useNuxtApp().$router
  try {
    await vi.waitFor(() => expect(app.get('main h1').text()).toBe(profile.name))
    await flushPromises()
    for (const region of ['main', 'aside']) {
      const surface = app.get(region)
      expect(surface.find('a[href="/app/teams/ops/spend"]').exists()).toBe(choice.spend)
      expect(surface.find('a[href="/app/teams/ops/wiki"]').exists()).toBe(choice.wiki)
      expect(surface.find('a[href="/app/wiki?team=ops#wiki-switches"]').exists()).toBe(
        choice.switches,
      )
    }

    if (choice.switches) {
      await router.push('/wiki?team=ops#wiki-switches')
      await vi.waitFor(() => {
        const switches = app.get('#wiki-switches')
        expect(switches.text()).toContain(
          enabled ? 'The wiki of team ops' : 'The wiki of this installation',
        )
      })
    }

    if (choice.wiki) {
      await router.push('/teams/web')
      await vi.waitFor(() => expect(app.get('main h1').text()).toBe(web.name))
      await flushPromises()
      for (const region of ['main', 'aside']) {
        const surface = app.get(region)
        expect(surface.find('a[href$="/spend"]').exists()).toBe(false)
        expect(surface.find('a[href$="/wiki"]').exists()).toBe(false)
      }
    }
  } finally {
    app.unmount()
  }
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

it('keeps a nonmember administrator’s bookmark when the roster is authorized', async () => {
  hub(refused('unknown_team', 404), {
    'GET /api/v1/me': [administrator],
    [`GET ${members}`]: [json(roster)],
  })
  await useSessionStore().load()
  const page = await mountSuspended(TeamHome, { route: '/teams/ops' })
  try {
    await vi.waitFor(() =>
      expect(useNuxtApp().$router.currentRoute.value.path).toBe('/teams/ops/members'),
    )
  } finally {
    page.unmount()
  }
})

it('keeps the existing denial when the roster is also refused', async () => {
  const standIn = hub(refused('unknown_team', 404), {
    [`GET ${members}`]: [refused('forbidden', 403)],
  })
  const page = await mountSuspended(TeamHome, { route: '/teams/ops' })
  try {
    await vi.waitFor(() =>
      expect(page.get('[role="alert"]').text()).toContain('There is no such team'),
    )
    expect(useNuxtApp().$router.currentRoute.value.path).toBe('/teams/ops')
    expect(page.find('a[href$="/teams/ops/members"]').exists()).toBe(false)
    expect(standIn.to('GET', members)).toHaveLength(1)
  } finally {
    page.unmount()
  }
})

it('does not fall back to the roster when the profile read is unavailable', async () => {
  const standIn = hub(refused('try_again', 503), { [`GET ${members}`]: [json(roster)] })
  const page = await mountSuspended(TeamHome, { route: '/teams/ops' })
  try {
    await vi.waitFor(() => expect(page.find('[role="alert"]').exists()).toBe(true))
    expect(useNuxtApp().$router.currentRoute.value.path).toBe('/teams/ops')
    expect(standIn.to('GET', members)).toHaveLength(0)
  } finally {
    page.unmount()
  }
})
