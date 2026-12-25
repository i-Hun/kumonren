import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import App from '~/app.vue'
import SkillFiles from '~/components/SkillFiles.vue'
import ProposalPage from '~/pages/proposals/[id].vue'
import VersionPage from '~/pages/skills/[name]/versions/[version].vue'
import SkillsPage from '~/pages/skills/index.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, refused } from '../hubStandIn'

const me = (id: string) => json({ person: { id, name: id }, form_key: `key-${id}` })
const draft = {
  versions: [{ version: 1, state: 'draft', sha256: 'abc' }],
  in_use: null,
  moves: 0,
  may_publish: true,
}
const text = { version: 1, sha256: 'abc', files: [{ path: 'SKILL.md', text: 'x' }], findings: [] }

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

  it('saves a draft with the form key and the digest that was seen', async () => {
    const { to } = await hub({
      'GET /api/v1/skills/invoices/history': [
        json({
          versions: [{ version: 1, state: 'draft', sha256: 'abc' }],
          in_use: null,
          moves: 0,
          may_publish: true,
        }),
      ],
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
      'GET /api/v1/skills/invoices/history': [
        json({
          versions: [{ version: 1, state: 'draft', sha256: 'abc' }],
          in_use: null,
          moves: 0,
          may_publish: true,
        }),
      ],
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
        }),
      ],
      'GET /api/v1/skills/invoices/history': [
        json({
          versions: [{ version: 1, state: 'published', sha256: 'abc' }],
          in_use: 1,
          moves: 1,
          may_publish: true,
        }),
      ],
      'GET /api/v1/skills/invoices/versions/1': [refused('try_again', 503)],
    })

    const page = await mountSuspended(ProposalPage, { route: '/proposals/c1' })

    await vi.waitFor(() => expect(page.text()).toContain('The hub cannot do this right now'))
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
