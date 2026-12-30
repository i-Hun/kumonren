import { mountSuspended } from '@nuxt/test-utils/runtime'
import { DOMWrapper, flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import { RouterLink } from 'vue-router'
import App from '~/app.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, page, refused } from '../hubStandIn'

const teams = [
  { slug: 'ops', name: 'Operations', mark: 'compass', may_edit: true },
  { slug: 'web', name: 'Web platform', mark: 'layers', may_edit: false },
]
const ada = json({ person: { id: 'ada', name: 'Ada' }, form_key: 'k' })
const bob = json({ person: { id: 'bob', name: 'Bob' }, form_key: 'k' })
let app: VueWrapper | undefined

async function open(route: string) {
  app?.unmount()
  const session = useSessionStore()
  session.$patch({ status: 'unknown', person: null, pagesOf: null })
  app = await mountSuspended(App, {
    route,
    attachTo: document.body,
    global: { components: { RouterLink }, stubs: { NuxtPage: true } },
  })
  return app
}

function hub(routes: Parameters<typeof hubStandIn>[0] = {}) {
  const answer = hubStandIn({
    'GET /api/v1/me': [ada],
    'GET /api/v1/agents': [json({ teams: ['web', 'ops'], models: [] })],
    'GET /api/v1/sessions': [page([])],
    'GET /api/v1/team-profiles': [json({ teams })],
    'GET /api/v1/wiki/settings': [
      json({
        installation: { enabled: true },
        personal: { enabled: true },
        teams: [{ team: 'ops', enabled: true }],
      }),
    ],
    ...routes,
  })
  vi.stubGlobal('fetch', answer.fetch)
  return answer
}

function board(shown: VueWrapper, path: string) {
  return shown.find(`a[href="/app${path}"][aria-current="page"]`)
}

async function space(shown: VueWrapper, name: string) {
  return vi.waitFor(() => {
    const button = shown.find<HTMLButtonElement>(`button[aria-label="Space: ${name}"]`)
    expect(button.exists(), `Space: ${name}`).toBe(true)
    return button
  })
}

async function choose(shown: VueWrapper, from: string, to: string) {
  const trigger = await space(shown, from)
  trigger.element.focus()
  await trigger.trigger('keydown', { key: 'ArrowDown' })
  const options = () =>
    [...document.querySelectorAll<HTMLElement>('[role="menuitemcheckbox"]')].map(
      (item) => new DOMWrapper(item),
    )
  const target = await vi.waitFor(() => {
    const items = options()
    expect(items.find((item) => item.text() === from)?.attributes('aria-checked')).toBe('true')
    const target = items.find((item) => item.text() === to)
    expect(target).toBeDefined()
    return target!
  })
  target.element.focus()
  await target.trigger('keydown', { key: 'Enter' })
  await space(shown, to)
}

function activeRouter() {
  return useNuxtApp().$router.currentRoute.value
}

afterEach(() => {
  app?.unmount()
  app = undefined
  localStorage.clear()
  sessionStorage.clear()
  vi.unstubAllGlobals()
})

it('uses the URL team before either the picker order or an explicit team query', async () => {
  hub()
  const shown = await open('/teams/ops/board?team=web')
  await space(shown, 'Operations')
  expect(board(shown, '/teams/ops/board').text()).toBe('Board')
  expect(shown.get('a[href="/app/teams/ops/conversations/new"]').text()).toBe('New conversation')
  expect(activeRouter().fullPath).toBe('/teams/ops/board?team=web')
})

it('does not point a team’s new conversation at Personal while its profile is loading', async () => {
  const pending = Promise.withResolvers<Response>()
  const backend = hub({ 'GET /api/v1/team-profiles': [() => pending.promise] })
  const shown = await open('/teams/ops/board')
  await vi.waitFor(() => expect(backend.to('GET', '/api/v1/team-profiles')).toHaveLength(1))
  const teamNewChat = shown.find('a[href="/app/teams/ops/conversations/new"]').exists()
  pending.resolve(json({ teams })())
  expect(teamNewChat).toBe(true)
  await space(shown, 'Operations')
})

it.each([
  ['/t/ops/work?team=web', '/teams/ops/conversations'],
  ['/wiki?team=ops', '/teams/ops/wiki'],
  ['/skills/work?scope=team/ops', '/teams/ops/skills'],
  ['/agents/work?scope=team/ops', '/teams/ops/agents'],
])('keeps the legacy address %s and shows its explicit space', async (path, selected) => {
  hub()
  const shown = await open('/')
  // Pass a URL as the browser does; mounting by route name normalizes Vue aliases.
  await useNuxtApp().$router.push(path)
  await space(shown, 'Operations')
  expect(activeRouter().fullPath).toBe(path)
  expect(board(shown, selected).exists()).toBe(true)
})

it('switches to both boards and can return to the personal board', async () => {
  hub()
  const shown = await open('/board')
  await space(shown, 'Personal')
  expect(board(shown, '/board').text()).toBe('My board')
  await choose(shown, 'Personal', 'Operations')
  await shown.get('a[href="/app/teams/ops/board"]').trigger('click')
  await vi.waitFor(() => expect(board(shown, '/teams/ops/board').text()).toBe('Board'))
  await choose(shown, 'Operations', 'Web platform')
  await shown.get('a[href="/app/teams/web/board"]').trigger('click')
  await vi.waitFor(() => expect(board(shown, '/teams/web/board').text()).toBe('Board'))
  await choose(shown, 'Web platform', 'Personal')
  expect(shown.get('a[href="/app/board"]').text()).toBe('My board')
})

it('only restores a remembered space at neutral entry and only for the same person', async () => {
  hub({ 'GET /api/v1/me': [ada, ada, ada, bob] })
  await space(await open('/teams/web/board'), 'Web platform')
  await space(await open('/'), 'Web platform')
  expect(activeRouter().fullPath).toBe('/teams/web')
  await space(await open('/appearance'), 'Personal')
  expect(activeRouter().fullPath).toBe('/appearance')
  await space(await open('/'), 'Personal')
  expect(activeRouter().fullPath).toBe('/')
})

it('keeps the personal actions without a space switch when there are no memberships', async () => {
  const backend = hub({ 'GET /api/v1/team-profiles': [json({ teams: [] })] })
  const shown = await open('/')
  await vi.waitFor(() => expect(backend.to('GET', '/api/v1/team-profiles')).toHaveLength(1))
  await flushPromises()
  expect(shown.find('button[aria-label^="Space:"]').exists()).toBe(false)
  expect(shown.get('a[href="/app/board"]').text()).toBe('My board')
  expect(shown.find('a[href="/app/"]').exists()).toBe(true)
  expect(shown.find('a[href="/app/appearance"]').exists()).toBe(true)
})

it('returns to the exact team URL after signed-out company entry, ahead of a remembered team', async () => {
  hub({
    'GET /api/v1/me': [ada, refused('unauthorized', 401), ada],
    'GET /api/v1/sign-in': [json({ kind: 'company', path: '/login/company?to=app' })],
  })
  await space(await open('/teams/ops/board'), 'Operations')
  const deepLink = '/teams/web/board?view=table#search'
  const signedOut = await open(deepLink)
  const button = await vi.waitFor(() => signedOut.get('a[href="/login/company?to=app"]'))
  button.element.addEventListener('click', (event) => event.preventDefault())
  await button.trigger('click')
  const returned = await open('/')
  await space(returned, 'Web platform')
  expect(activeRouter().fullPath).toBe(deepLink)
  expect(board(returned, '/teams/web/board').exists()).toBe(true)
})
