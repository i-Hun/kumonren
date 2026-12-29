import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import WikiPage from '~/pages/wiki/[id].vue'
import WikiList from '~/pages/wiki/index.vue'
import { useSessionStore } from '~/stores/session'
import { ended, hubStandIn, json } from '../hubStandIn'

const team = { team: 'ops', guidance: 'Prefer stable versions.', may_change: false }
const link = { page: 'plan', team: 'ops', project: 'release-1', review: false, facts: [] }
const page = {
  id: 'plan',
  team: null as string | null,
  kind: 'project',
  agent: '',
  may_edit: true,
  may_delete: true,
  confirmed_at: '2027-01-04T05:00:00Z',
  history: [{ title: 'Private plan', version: 1, statements: [] }],
}

async function hub(reads: (() => Response)[], details = page) {
  const standIn = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'owner', name: 'Ann' }, form_key: 'key' })],
    'GET /api/v1/agents': [json({ teams: ['ops'], models: ['m-1'], model: 'm-1' })],
    'GET /api/v1/sessions': [json({ conversations: [] })],
    'GET /api/v1/spend': [json({})],
    'GET /api/v1/wiki/pages/plan': [json(details)],
    'GET /api/v1/wiki/pages': [json({ pages: [] })],
    'GET /api/v1/wiki/settings': [
      json({
        installation: { enabled: true, may_change: false },
        personal: { enabled: true, may_change: true },
        collection: { paused: false, last_at: '', changes: 0, tokens: 0, pages: [] },
        teams: [{ team: 'ops', enabled: true, may_change: false }],
      }),
    ],
    'GET /api/v1/wiki/sharing': reads,
    'PUT /api/v1/wiki/sharing': [ended],
  })
  vi.stubGlobal('fetch', standIn.fetch)
  await useSessionStore().load()
  return () => standIn.to('PUT', '/api/v1/wiki/sharing').map((one) => one.body)
}

async function press(opened: VueWrapper, label: string) {
  await opened
    .findAll('button')
    .find((one) => one.text() === label)!
    .trigger('click')
  await flushPromises()
}

afterEach(() => vi.unstubAllGlobals())

it('links only the selected project, automatically unless the owner chooses review', async () => {
  const changes = await hub([
    json({ links: [{ ...link, page: 'other', project: 'other-project' }], teams: [team] }),
    json({ links: [link], teams: [team] }),
    json({ links: [{ ...link, review: true }], teams: [team] }),
  ])
  const opened = await mountSuspended(WikiPage, { route: '/wiki/plan' })
  await vi.waitFor(() => expect(opened.text()).toContain(team.guidance))
  expect(opened.text()).not.toContain('other-project')
  const project = opened.get('[aria-label="Team project"]')
  await project.setValue('Private plan')
  await opened.get('form').trigger('submit')
  expect(changes()).toEqual([])
  await project.setValue('release-1')
  await opened.get('form').trigger('submit')
  await flushPromises()
  expect(opened.text()).toContain('Published automatically')
  await opened.get('[role="switch"]').trigger('click')
  await opened.get('form').trigger('submit')
  await flushPromises()
  expect(opened.text()).toContain('Confirmation required')
  const body = { action: 'link', page: 'plan', team: 'ops', project: 'release-1' }
  expect(changes()).toEqual([
    { ...body, review: false },
    { ...body, review: true },
  ])
  opened.unmount()
})

it.each([{ kind: 'person' }, { agent: 'ops/release' }, { team: 'ops', may_edit: false }])(
  'does not offer a personal link on %o',
  async (fields) => {
    await hub([json({ links: [], teams: [team] })], { ...page, ...fields })
    const opened = await mountSuspended(WikiPage, { route: '/wiki/plan' })
    await vi.waitFor(() => expect(opened.text()).toContain('Private plan'))
    await flushPromises()
    expect(opened.text()).not.toContain('Link project')
    opened.unmount()
  },
)

const pending = { id: 'v1', field: 'Version', value: '1.2.3', published: false }
const published = { ...pending, published: true }

it('lets the owner confirm and revoke a fact, reading the result back from the hub', async () => {
  const changes = await hub(
    [[pending], [published], []].map((facts) =>
      json({ links: [{ ...link, review: true, facts }], teams: [team] }),
    ),
  )
  const list = await mountSuspended(WikiList, { route: '/wiki' })
  await vi.waitFor(() => expect(list.text()).toContain('Version: 1.2.3'))
  expect(list.text()).toContain('Pending')
  await press(list, 'Confirm')
  expect(list.text()).toContain('Published')
  expect(list.text()).not.toContain('Pending')
  await press(list, 'Revoke')
  expect(list.text()).not.toContain('1.2.3')
  expect(changes()).toEqual([
    { action: 'confirm', id: 'v1' },
    { action: 'revoke', id: 'v1' },
  ])
  list.unmount()
})

it('still offers revoke and unlink but not confirmation after losing team access', async () => {
  const changes = await hub([
    json({ links: [{ ...link, facts: [pending] }], teams: [] }),
    json({ links: [link], teams: [] }),
    json({ links: [], teams: [] }),
  ])
  const list = await mountSuspended(WikiList, { route: '/wiki' })
  await vi.waitFor(() => expect(list.text()).toContain('Version: 1.2.3'))
  expect(list.findAll('button').some((button) => button.text() === 'Confirm')).toBe(false)
  await press(list, 'Revoke')
  await press(list, 'Unlink')
  expect(list.text()).not.toContain(link.project)
  expect(changes()).toEqual([
    { action: 'revoke', id: 'v1' },
    { action: 'unlink', page: 'plan' },
  ])
  list.unmount()
})

it('only edits guidance for allowed teams and counts UTF-8 bytes', async () => {
  const lead = { ...team, team: 'app', may_change: true }
  const guidance = 'é'.repeat(250)
  const changes = await hub([
    json({ links: [], teams: [team, lead] }),
    json({ links: [], teams: [team, { ...lead, guidance }] }),
  ])
  const list = await mountSuspended(WikiList, { route: '/wiki' })
  await vi.waitFor(() => expect(list.text()).toContain('Save guidance'))
  expect(list.find('[aria-label="Guidance for ops"]').exists()).toBe(false)
  const input = list.get('[aria-label="Guidance for app"]')
  const form = list.get('form[aria-label="Extraction guidance for app"]')
  await input.setValue(`${guidance}!`)
  await form.trigger('submit')
  await flushPromises()
  expect(changes()).toEqual([])
  await input.setValue(guidance)
  await form.trigger('submit')
  await flushPromises()
  expect(changes()).toEqual([{ action: 'guide', team: 'app', guidance }])
  list.unmount()
})
