import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import App from '~/app.vue'
import SkillFiles from '~/components/SkillFiles.vue'
import ProposalPage from '~/pages/proposals/[id].vue'
import SkillPage from '~/pages/skills/[name]/index.vue'
import VersionPage from '~/pages/skills/[name]/versions/[version].vue'
import SkillsPage from '~/pages/skills/index.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, refused } from '../hubStandIn'

const me = (id: string) => json({ person: { id, name: id }, form_key: `key-${id}` })
const draft = {
  versions: [{ version: 1, state: 'draft', sha256: 'abc' }],
  in_use: null,
  moves: 0,
  archive_revision: 0,
  resource_id: '43',
  may_publish: true,
  releases: [],
  retired: false,
  retirements: [],
  people: [],
  agent_changes: [],
}
const text = { version: 1, sha256: 'abc', files: [{ path: 'SKILL.md', text: 'x' }], findings: [] }

const creation = {
  before: null,
  after: 1,
  conversation: null,
  conversation_name: null,
  outside: false,
  changed_at: '2026-01-01T00:00:00Z',
}
const created = {
  ...draft,
  versions: [{ version: 1, state: 'published', changed_at: creation.changed_at, changed_by: 'p1' }],
  in_use: 1,
  moves: 7,
}

/** A hub where p1 is signed in. */
async function hub(routes: Parameters<typeof hubStandIn>[0]) {
  const standIn = hubStandIn({
    'GET /api/v1/me': [me('p1')],
    'GET /api/v1/sign-in': [json({ kind: 'token' })],
    ...routes,
  })
  vi.stubGlobal('fetch', standIn.fetch)
  await useSessionStore().load()
  return standIn
}

afterEach(() => vi.unstubAllGlobals())

describe('skills', () => {
  it('lists the skills in use', async () => {
    await hub({
      'GET /api/v1/skills': [
        json({
          in_use: [
            {
              scope: 'team/ops',
              name: 'invoices',
              description: 'Reconciles invoices.',
              version: 3,
              sha256: 'a',
            },
          ],
          written: [],
        }),
      ],
    })

    const page = await mountSuspended(SkillsPage)

    await vi.waitFor(() => expect(page.text()).toContain('Reconciles invoices.'))
    expect(page.text()).toContain('team/ops, version 3')
  })

  it('restores the version before an agent change using the current move count', async () => {
    const changed_at = '2026-01-01T00:00:00Z'
    const agent_changes = [
      {
        before: 2,
        after: 3,
        conversation: null,
        conversation_name: 'review-invoices',
        outside: false,
        changed_at,
      },
      {
        before: null,
        after: 2,
        conversation: null,
        conversation_name: null,
        outside: true,
        changed_at: '2025-12-31T00:00:00Z',
      },
    ]
    const history = {
      versions: [2, 3, 4].map((version) => ({
        version,
        state: 'published',
        changed_at,
        changed_by: 'p1',
      })),
      in_use: 4,
      moves: 7,
      resource_id: '42',
      may_publish: true,
      releases: [],
      retirements: [],
      people: [],
      agent_changes,
    }
    const { to } = await hub({
      'GET /api/v1/skills/invoices': [
        json({ version: 4, description: '', files: [] }),
        json({ version: 2, description: '', files: [] }),
      ],
      'GET /api/v1/skills/invoices/history': [
        json(history),
        json({ ...history, in_use: 2, moves: 8 }),
      ],
      'GET /api/v1/skill-curator/skills': [refused('forbidden', 403)],
      'GET /api/v1/skills/invoices/access': [json({ changes: [], people: [] })],
      'PUT /api/v1/skills/invoices/in-use': [json({ moves: 8 })],
    })
    const page = await mountSuspended(SkillPage, {
      route: '/skills/invoices?scope=personal%2Fp1',
    })
    const restore = await vi.waitFor(() => {
      const buttons = page.findAll('button').filter((b) => b.text().startsWith('Restore '))
      expect(buttons.map((b) => b.text())).toEqual(['Restore version 2'])
      return buttons[0]!
    })

    expect(page.get('a[href$="/c/review-invoices"]').text()).toBe('review-invoices')
    await restore.trigger('click')
    await vi.waitFor(() => expect(page.text()).toContain('In use: version 2'))
    const writes = to('PUT', '/api/v1/skills/invoices/in-use')
    expect(writes.map(({ query, body }) => ({ query, body }))).toEqual([
      { query: { scope: 'personal/p1' }, body: { version: 2, moves: 7, resource_id: '42' } },
    ])
    expect(page.text()).toContain('no previous version')
  })

  it('archives an agent-created skill using its resource, release and archive revision', async () => {
    const { to } = await hub({
      'GET /api/v1/skills/invoices': [
        json({ version: 1, description: 'Reconciles invoices.', files: [] }),
        refused('unknown_skill', 404),
      ],
      'GET /api/v1/skills/invoices/history': [
        json({
          ...created,
          archive_revision: 2,
          agent_changes: [{ ...creation, can_archive: true }],
        }),
        json({
          ...created,
          archive_revision: 3,
          agent_changes: [{ ...creation, can_archive: false }],
        }),
      ],
      'GET /api/v1/skill-curator/skills': [refused('forbidden', 403)],
      'GET /api/v1/skills/invoices/access': [json({ changes: [], people: [] })],
      'PUT /api/v1/skills/invoices/history/archive-creation': [json({ replayed: false })],
    })
    const page = await mountSuspended(SkillPage, {
      route: '/skills/invoices?scope=personal%2Fp1',
    })
    const button = await vi.waitFor(() => {
      const archive = page
        .findAll('button')
        .find((button) => button.text() === 'Archive skill creation')
      expect(archive).toBeDefined()
      return archive!
    })

    await button.trigger('click')

    await vi.waitFor(() => {
      expect(page.text()).toContain('No version is in use.')
      expect(page.get('a[href*="/versions/1"]').text()).toBe('Version 1')
      expect(page.findAll('button').map((button) => button.text())).not.toContain(
        'Archive skill creation',
      )
    })
    const writes = to('PUT', '/api/v1/skills/invoices/history/archive-creation')
    expect(writes.map(({ query, body }) => ({ query, body }))).toEqual([
      {
        query: { scope: 'personal/p1' },
        body: { version: 1, moves: 7, resource_id: '43', archive_revision: 2 },
      },
    ])
  })
  it.each([
    ['stale creation', true, false, created.resource_id],
    ['history from an older hub', true, true, undefined],
    ['read-only history', false, true, created.resource_id],
  ])('offers no creation archive for %s', async (_, may_publish, can_archive, resource_id) => {
    const change = { ...creation, can_archive }
    await hub({
      'GET /api/v1/skills/invoices': [json({ version: 1, description: '', files: [] })],
      'GET /api/v1/skills/invoices/history': [
        json({ ...created, resource_id, may_publish, agent_changes: [change] }),
      ],
      'GET /api/v1/skill-curator/skills': [refused('forbidden', 403)],
      'GET /api/v1/skills/invoices/access': [json({ changes: [], people: [] })],
    })
    const page = await mountSuspended(SkillPage, {
      route: '/skills/invoices?scope=personal%2Fp1',
    })

    await vi.waitFor(() => expect(page.text()).toContain('no previous version'))
    expect(page.findAll('button').map((button) => button.text())).not.toContain(
      'Archive skill creation',
    )
  })

  it('saves a draft with the form key and the digest that was seen', async () => {
    const { to } = await hub({
      'GET /api/v1/skills/invoices/history': [json(draft)],
      'GET /api/v1/skills/invoices/versions/1': [
        json({ version: 1, sha256: 'abc', files: [{ path: 'SKILL.md', text: 'x' }], findings: [] }),
      ],
      'PUT /api/v1/skills/invoices/versions/1': [json({ replayed: false })],
    })

    const page = await mountSuspended(VersionPage, {
      route: '/skills/invoices/versions/1?scope=personal%2Fp1',
    })
    const save = () => page.findAll('button').find((button) => button.text() === 'Save draft')
    await vi.waitFor(() => expect(save()).toBeDefined())
    await save()!.trigger('click')

    await vi.waitFor(() => expect(page.text()).toContain('Saved.'))
    const [sent] = to('PUT', '/api/v1/skills/invoices/versions/1')
    expect(sent!.headers.get('x-form-key')).toBe('key-p1')
    expect(sent!.body).toEqual({ files: [{ path: 'SKILL.md', text: 'x' }], seen: 'abc' })
  })

  it('does not send a draft to review while it has unsaved text', async () => {
    await hub({
      'GET /api/v1/skills/invoices/history': [json(draft)],
      'GET /api/v1/skills/invoices/versions/1': [
        json({ version: 1, sha256: 'abc', files: [{ path: 'SKILL.md', text: 'x' }], findings: [] }),
      ],
    })

    const page = await mountSuspended(VersionPage, {
      route: '/skills/invoices/versions/1?scope=personal%2Fp1',
    })
    const send = () => page.findAll('button').find((button) => button.text() === 'Send to review')
    await vi.waitFor(() => expect(send()).toBeDefined())
    expect(send()!.attributes('disabled')).toBeUndefined()
    await page.find('textarea').setValue('y')

    expect(send()!.attributes('disabled')).toBeDefined()
  })

  it('offers no editor when the history cannot be read', async () => {
    await hub({
      'GET /api/v1/skills/invoices/history': [refused('try_again', 503)],
    })

    const page = await mountSuspended(VersionPage, {
      route: '/skills/invoices/versions/1?scope=team%2Fops',
    })

    await vi.waitFor(() => expect(page.text()).toContain('The hub cannot do this right now'))
    expect(page.find('textarea').exists()).toBe(false)
  })

  it('does not start a new version without the text of the one before', async () => {
    await hub({
      'GET /api/v1/skills/invoices/history': [
        json({
          versions: [{ version: 1, state: 'published', sha256: 'abc' }],
          in_use: 1,
          moves: 1,
          may_publish: true,
          agent_changes: [],
        }),
      ],
      'GET /api/v1/skills/invoices/versions/1': [refused('try_again', 503)],
    })

    const page = await mountSuspended(VersionPage, {
      route: '/skills/invoices/versions/2?scope=team%2Fops',
    })

    await vi.waitFor(() => expect(page.text()).toContain('The hub cannot do this right now'))
    expect(page.find('textarea').exists()).toBe(false)
  })

  it('offers no decision when the text before a change cannot be read', async () => {
    await hub({
      'GET /api/v1/skill-proposals/c1': [
        json({
          id: 'c1',
          scope: 'team/ops',
          name: 'invoices',
          from: 'personal/p2',
          base: 1,
          note: 'shorter',
          state: 'waiting',
          files: [{ path: 'SKILL.md', text: 'y' }],
          people: [{ id: 'p2', name: 'Bob' }],
        }),
      ],
      'GET /api/v1/skills/invoices/history': [
        json({
          versions: [{ version: 1, state: 'published', sha256: 'abc' }],
          in_use: 1,
          moves: 1,
          may_publish: true,
          agent_changes: [],
        }),
      ],
      'GET /api/v1/skills/invoices/versions/1': [refused('try_again', 503)],
    })
    const page = await mountSuspended(ProposalPage, { route: '/proposals/c1' })
    await vi.waitFor(() => expect(page.text()).toContain('The hub cannot do this right now'))
    expect(page.text()).toContain('From Bob to team/ops')
    expect(page.text()).not.toContain('Take as version')
  })

  it('keep the typed text for the same person after the session ended, not for another', async () => {
    const { to } = await hub({
      'GET /api/v1/me': [me('p1'), me('p1'), me('p1'), me('p2')],
      'GET /api/v1/skills/invoices/history': [json(draft)],
      'GET /api/v1/skills/invoices/versions/1': [json(text)],
      'PUT /api/v1/skills/invoices/versions/1': [refused('unauthorized', 401)],
    })
    const session = useSessionStore()
    const app = await mountSuspended(App, {
      route: '/skills/invoices/versions/1?scope=personal%2Fp1',
    })
    await vi.waitFor(() => expect(app.find('textarea').exists()).toBe(true))
    await app.find('textarea').setValue('Long work')
    await app
      .findAll('button')
      .find((button) => button.text() === 'Save draft')!
      .trigger('click')
    await vi.waitFor(() => expect(app.text()).toContain('Local access token'))

    await session.load()
    await flushPromises()
    expect(app.text()).not.toContain('Local access token')
    expect(app.text()).not.toContain('You are not signed in')
    expect(app.find('textarea').element.value).toBe('Long work')

    const reads = to('GET', '/api/v1/skills/invoices/versions/1').length
    await session.load()
    await vi.waitFor(() =>
      expect(to('GET', '/api/v1/skills/invoices/versions/1').length).toBeGreaterThan(reads),
    )
    await vi.waitFor(() => expect(app.find('textarea').element.value).toBe('x'))
  })

  it('names the field that the hub refused and what the check found', async () => {
    const finding = { file: 'SKILL.md', code: 'no_name', detail: 'name' }
    await hub({
      'GET /api/v1/skills/invoices/history': [json(draft)],
      'GET /api/v1/skills/invoices/versions/1': [json(text)],
      'PUT /api/v1/skills/invoices/versions/1': [json({ error: 'invalid', field: 'files' }, 422)],
      'POST /api/v1/skills/invoices/versions/1/steps': [
        json({ error: 'check_failed', findings: [finding] }, 422),
      ],
    })
    const page = await mountSuspended(VersionPage, {
      route: '/skills/invoices/versions/1?scope=personal%2Fp1',
    })
    const click = (name: string) =>
      page
        .findAll('button')
        .find((button) => button.text() === name)!
        .trigger('click')
    await vi.waitFor(() => expect(page.text()).toContain('Save draft'))
    await click('Save draft')
    await vi.waitFor(() => expect(page.text()).toContain('The field "files" is not valid.'))
    await click('Send to review')
    await vi.waitFor(() => expect(page.text()).toContain('SKILL.md: no name name'))
    expect(page.text()).toContain('The text did not pass the check.')
  })

  it('shows the text of a skill as text, never as HTML', async () => {
    const page = await mountSuspended(SkillFiles, {
      props: { files: [{ path: 'SKILL.md', text: '<img src="x" onerror="alert(1)">' }] },
    })

    expect(page.find('img').exists()).toBe(false)
    expect(page.text()).toContain('<img src="x"')
  })
})
