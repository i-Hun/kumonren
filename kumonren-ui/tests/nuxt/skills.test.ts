import { mountSuspended } from '@nuxt/test-utils/runtime'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { clearNuxtState } from '#imports'
import SkillFiles from '~/components/SkillFiles.vue'
import ProposalPage from '~/pages/proposals/[id].vue'
import VersionPage from '~/pages/skills/[name]/versions/[version].vue'
import SkillsPage from '~/pages/skills/index.vue'

interface Asked {
  method: string
  path: string
  formKey: string | null
  body: string
}

const signedIn = { body: { person: { id: 'p1', name: 'Ann' }, form_key: 'key-1' } }

/** A hub that answers from a table of `METHOD path`, and keeps what it was asked. */
function hub(answers: Record<string, { status?: number; body: unknown }>): Asked[] {
  const asked: Asked[] = []
  vi.stubGlobal('fetch', async (request: Request) => {
    const path = new URL(request.url).pathname
    asked.push({
      method: request.method,
      path,
      formKey: request.headers.get('x-form-key'),
      body: request.method === 'GET' ? '' : await request.text(),
    })
    const answer = answers[`${request.method} ${path}`] ?? {
      status: 404,
      body: { error: 'unknown_skill' },
    }
    return new Response(JSON.stringify(answer.body), {
      status: answer.status ?? 200,
      headers: { 'content-type': 'application/json' },
    })
  })
  return asked
}

afterEach(() => {
  vi.unstubAllGlobals()
  clearNuxtState()
})

describe('skills', () => {
  it('asks a person without a session to sign in', async () => {
    hub({ 'GET /api/v1/me': { status: 401, body: { error: 'unauthorized' } } })

    const page = await mountSuspended(SkillsPage)

    await vi.waitFor(() => expect(page.text()).toContain('Sign in first'))
  })

  it('lists the skills in use', async () => {
    hub({
      'GET /api/v1/me': signedIn,
      'GET /api/v1/skills': {
        body: {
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
        },
      },
    })

    const page = await mountSuspended(SkillsPage)

    await vi.waitFor(() => expect(page.text()).toContain('Reconciles invoices.'))
    expect(page.text()).toContain('team/ops, version 3')
  })

  it('saves a draft with the form key and the digest that was seen', async () => {
    const asked = hub({
      'GET /api/v1/me': signedIn,
      'GET /api/v1/skills/invoices/history': {
        body: {
          versions: [{ version: 1, state: 'draft', sha256: 'abc' }],
          in_use: null,
          moves: 0,
          may_publish: true,
        },
      },
      'GET /api/v1/skills/invoices/versions/1': {
        body: { version: 1, sha256: 'abc', files: [{ path: 'SKILL.md', text: 'x' }], findings: [] },
      },
      'PUT /api/v1/skills/invoices/versions/1': { body: { replayed: false } },
    })

    const page = await mountSuspended(VersionPage, {
      route: '/skills/invoices/versions/1?scope=personal%2Fp1',
    })
    const save = () => page.findAll('button').find((button) => button.text() === 'Save draft')
    await vi.waitFor(() => expect(save()).toBeDefined())
    await save()!.trigger('click')

    await vi.waitFor(() => expect(page.text()).toContain('Saved.'))
    const sent = asked.find((request) => request.method === 'PUT')!
    expect(sent.formKey).toBe('key-1')
    expect(JSON.parse(sent.body)).toEqual({ files: [{ path: 'SKILL.md', text: 'x' }], seen: 'abc' })
  })

  it('does not send a draft to review while it has unsaved text', async () => {
    hub({
      'GET /api/v1/me': signedIn,
      'GET /api/v1/skills/invoices/history': {
        body: {
          versions: [{ version: 1, state: 'draft', sha256: 'abc' }],
          in_use: null,
          moves: 0,
          may_publish: true,
        },
      },
      'GET /api/v1/skills/invoices/versions/1': {
        body: { version: 1, sha256: 'abc', files: [{ path: 'SKILL.md', text: 'x' }], findings: [] },
      },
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
    hub({
      'GET /api/v1/me': signedIn,
      'GET /api/v1/skills/invoices/history': { status: 503, body: { error: 'try_again' } },
    })

    const page = await mountSuspended(VersionPage, {
      route: '/skills/invoices/versions/1?scope=team%2Fops',
    })

    await vi.waitFor(() => expect(page.text()).toContain('The hub is busy'))
    expect(page.find('textarea').exists()).toBe(false)
  })

  it('does not start a new version without the text of the one before', async () => {
    hub({
      'GET /api/v1/me': signedIn,
      'GET /api/v1/skills/invoices/history': {
        body: {
          versions: [{ version: 1, state: 'published', sha256: 'abc' }],
          in_use: 1,
          moves: 1,
          may_publish: true,
        },
      },
      'GET /api/v1/skills/invoices/versions/1': { status: 503, body: { error: 'try_again' } },
    })

    const page = await mountSuspended(VersionPage, {
      route: '/skills/invoices/versions/2?scope=team%2Fops',
    })

    await vi.waitFor(() => expect(page.text()).toContain('The hub is busy'))
    expect(page.find('textarea').exists()).toBe(false)
  })

  it('offers no decision when the text before a change cannot be read', async () => {
    hub({
      'GET /api/v1/me': signedIn,
      'GET /api/v1/skill-proposals/c1': {
        body: {
          id: 'c1',
          scope: 'team/ops',
          name: 'invoices',
          from: 'personal/p2',
          base: 1,
          note: 'shorter',
          state: 'waiting',
          files: [{ path: 'SKILL.md', text: 'y' }],
        },
      },
      'GET /api/v1/skills/invoices/history': {
        body: {
          versions: [{ version: 1, state: 'published', sha256: 'abc' }],
          in_use: 1,
          moves: 1,
          may_publish: true,
        },
      },
      'GET /api/v1/skills/invoices/versions/1': { status: 503, body: { error: 'try_again' } },
    })

    const page = await mountSuspended(ProposalPage, { route: '/proposals/c1' })

    await vi.waitFor(() => expect(page.text()).toContain('The hub is busy'))
    expect(page.text()).not.toContain('Take as version')
  })

  it('shows the text of a skill as text, never as HTML', async () => {
    const page = await mountSuspended(SkillFiles, {
      props: { files: [{ path: 'SKILL.md', text: '<img src="x" onerror="alert(1)">' }] },
    })

    expect(page.find('img').exists()).toBe(false)
    expect(page.text()).toContain('<img src="x"')
  })
})
