import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import SkillImportPage from '~/pages/skill-import.vue'
import { useChatStore } from '~/stores/chat'
import { useSessionStore } from '~/stores/session'
import { importProblem, leftOutText } from '~/utils/skillImport'
import { hubStandIn, json, noAnswer, refused } from '../hubStandIn'

const route = '/api/v1/skill-imports'
const commit = '7fd1a60b01f91b314f59955a4e4d4e80d8edf11d'
const kit = {
  id: 'i1',
  scope: 'personal/p1',
  source: {
    kind: 'git',
    url: 'https://github.com/octo/kit',
    commit,
    path: 'skills',
    package_sha256: 'd'.repeat(64),
  },
  skills: [{ name: 'invoices', version: 2, sha256: 'abc' }],
  left_out: [
    { path: 'hooks/hooks.json', reason: 'hook' },
    { path: '', reason: 'report_cut' },
  ],
  mcp_servers: [{ name: 'docs', url: 'https://mcp.example.com/mcp', transport: 'http' }],
  imported_by: 'p1',
  imported_at: '2026-12-26T08:00:00Z',
}
const upload = {
  ...kit,
  id: 'i0',
  source: { ...kit.source, kind: 'archive', url: '', commit: '', path: '' },
  skills: [],
  mcp_servers: [],
  imported_by: 'p2',
}

async function open(
  routes: Parameters<typeof hubStandIn>[0] = {},
  { administrator = false, teams = ['ops'] } = {},
) {
  const standIn = hubStandIn({
    'GET /api/v1/me': [
      json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1', administrator }),
    ],
    'GET /api/v1/agents': [json({ model: 'm-1', models: ['m-1'], teams })],
    [`GET ${route}`]: [json({ imports: [] })],
    ...routes,
  })
  vi.stubGlobal('fetch', standIn.fetch)
  await useSessionStore().load()
  const page = await mountSuspended(SkillImportPage)
  await vi.waitFor(() => expect(page.text()).not.toContain('Loading…'))
  await flushPromises()
  return { page, ...standIn }
}

async function fromGit(page: VueWrapper, directory = '') {
  await page.get('input[placeholder^="https://github.com"]').setValue(` ${kit.source.url} `)
  await page.findAll('input.font-mono, .font-mono input')[1]!.setValue(commit)
  if (directory) await page.get('input[placeholder="skills/invoices"]').setValue(directory)
  await page.get('form').trigger('submit')
  await flushPromises()
}

async function fromFile(page: VueWrapper, file: File) {
  await page.findAll('button[role="radio"]')[1]!.trigger('click')
  await flushPromises()
  const input = page.get('input[type="file"]')
  Object.defineProperty(input.element, 'files', { value: [file], configurable: true })
  await input.trigger('change')
  await page.get('form').trigger('submit')
  await flushPromises()
}

afterEach(() => {
  useChatStore().forget()
  vi.unstubAllGlobals()
})

describe('the import of skills', () => {
  it('sends a commit with its directory and shows what came of it', async () => {
    const { page, to } = await open({
      [`POST ${route}`]: [json(kit)],
      [`GET ${route}`]: [json({ imports: [upload] }), json({ imports: [kit, upload] })],
    })
    await fromGit(page, 'skills')

    const [sent] = to('POST', route)
    expect(sent!.query).toEqual({ scope: 'personal/p1' })
    expect(sent!.headers.get('x-form-key')).toBe('key-1')
    expect(sent!.body).toEqual({ url: kit.source.url, commit, path: 'skills' })
    expect(page.get('[role="status"]').text()).toBe('1 draft, 2 left out.')
    expect(page.get('ul[aria-label="Drafts"] a').attributes('href')).toBe(
      '/app/skills/invoices/versions/2?scope=personal/p1',
    )
    expect(page.text()).toContain('hooks/hooks.json: a hook')
    expect(page.text()).toContain('The package: there was more')
    expect(page.text()).toContain('docs: https://mcp.example.com/mcp (http)')
    // Somebody who is no administrator gets no link to a page that says no.
    expect(page.find('a[href="/app/mcp-servers"]').exists()).toBe(false)
    // The new one is shown above, not twice.
    const rows = page.findAll('ul[aria-label="Earlier imports"] > li')
    expect(rows.map((row) => row.get('summary').text())).toEqual([
      expect.stringMatching(/^An uploaded archive.*by p2, 0 drafts, 2 left out$/s),
    ])
    expect(rows[0]!.text()).toContain('No draft was made.')
  })

  it('sends the bytes of an archive', async () => {
    const { page, to } = await open({ [`POST ${route}`]: [json(upload)] })
    await fromFile(page, new File([new Uint8Array([80, 75, 255, 0])], 'kit.zip'))
    await vi.waitFor(() => expect(to('POST', route)).toHaveLength(1))
    expect(to('POST', route)[0]!.body).toEqual({ archive: 'UEv/AA==' })
  })

  it('sends no empty file and none over the limit', async () => {
    const { page, to } = await open()
    await fromFile(page, new File([], 'kit.zip'))
    expect(page.text()).toContain('The file is empty.')
    const large = new File(['x'], 'kit.zip')
    Object.defineProperty(large, 'size', { value: 10_000_001 })
    await fromFile(page, large)
    expect(page.text()).toContain('The archive is too large')
    expect(to('POST', route)).toHaveLength(0)
  })

  it('says why nothing was imported, with what was left out', async () => {
    const { page, to } = await open({
      [`POST ${route}`]: [
        json(
          {
            error: 'nothing_to_import',
            path: '',
            left_out: [{ path: 'run.sh', reason: 'script' }],
          },
          422,
        ),
        refused('commit_required', 422),
        noAnswer,
      ],
    })
    await fromGit(page)
    expect(page.get('[role="alert"]').text()).toContain('There is no skill in the package')
    expect(page.text()).toContain('run.sh: a script')
    await fromGit(page)
    expect(page.get('[role="alert"]').text()).toContain('Give the full commit')
    expect(page.text()).not.toContain('run.sh')
    // Nobody knows if it was imported, so the list is read again.
    const reads = to('GET', route).length
    await fromGit(page)
    expect(page.get('[role="alert"]').text()).toContain('It is not known if it got this')
    expect(to('GET', route)).toHaveLength(reads + 1)
  })

  it('offers the teams, and the company to an administrator, and reads the chosen one', async () => {
    const { page, to } = await open(
      {
        [`GET ${route}`]: [
          (asked) =>
            asked.query.scope === 'company'
              ? refused('forbidden', 403)()
              : json({ imports: [{ ...kit, scope: asked.query.scope }] })(),
        ],
      },
      { administrator: true },
    )
    const select = page.findComponent({ name: 'USelect' })
    expect((select.props('items') as { value: string }[]).map((one) => one.value)).toEqual([
      'personal/p1',
      'team/ops',
      'company',
    ])
    expect(page.find('a[href="/app/mcp-servers"]').exists()).toBe(true)
    select.vm.$emit('update:modelValue', 'team/ops')
    await flushPromises()
    expect(to('GET', route).at(-1)!.query).toEqual({ scope: 'team/ops' })
    expect(page.get('ul[aria-label="Drafts"] a').attributes('href')).toContain('scope=team/ops')
    // The hub decides, whatever this page offers.
    select.vm.$emit('update:modelValue', 'company')
    await flushPromises()
    expect(page.text()).toContain('You may read here but not write')
    expect(page.find('ul[aria-label="Earlier imports"]').exists()).toBe(false)
  })
})

describe('a late list', () => {
  it('of another choice is not shown for this one', async () => {
    let answerOps = (_: Response) => {}
    const { page } = await open({
      [`GET ${route}`]: [
        (asked) =>
          asked.query.scope === 'team/ops'
            ? new Promise<Response>((resolve) => (answerOps = resolve))
            : json({ imports: [] })(),
      ],
    })
    const select = page.findComponent({ name: 'USelect' })
    select.vm.$emit('update:modelValue', 'team/ops')
    await flushPromises()
    select.vm.$emit('update:modelValue', 'personal/p1')
    await flushPromises()
    answerOps(json({ imports: [kit] })())
    await flushPromises()
    expect(page.text()).toContain('There is none here yet.')
  })
})

describe('the words about an import', () => {
  it('name the path that made the hub refuse, and the limit when it gave no reason', () => {
    expect(importProblem({ status: 422, code: 'path_escape', path: '../x.md' })).toBe(
      'A path in the package leads out of it, so all of it is refused: ../x.md',
    )
    expect(importProblem({ status: 413, code: 'no_reason_given' })).toContain('too large')
    expect(importProblem({ status: 503, code: 'try_again' })).toContain('Try again')
  })

  it('show a reason that this page does not know', () => {
    expect(leftOutText({ path: 'a', reason: 'new_reason' as 'hook' })).toBe('a: new reason.')
  })
})
