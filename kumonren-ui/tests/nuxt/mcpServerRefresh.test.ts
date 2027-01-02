import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import McpServersPage from '~/pages/mcp-servers.vue'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json } from '../hubStandIn'

const tool = (name: string, mode: string) => ({ name, description: `Does ${name}`, mode })
const published = {
  url: 'http://crm/mcp',
  protocol: '2026-07-28',
  key: 'shared',
  description: 'Customers',
  tools: [{ ...tool('find', 'allow'), show_error_text: true }, tool('drop', 'ask_alone')],
}
// The draft claims the permission for tools that nobody gave it to.
const said = {
  ...published,
  tools: [
    tool('find', 'allow'),
    { ...tool('drop', 'ask_alone'), show_error_text: true },
    { ...tool('send', 'ask'), show_error_text: true },
  ],
}

async function press(page: VueWrapper, label: string) {
  const named = page.find(`button[aria-label="${label}"]`)
  const button = named.exists()
    ? named
    : page.findAll('button').find((one) => one.text() === label)!
  await button.trigger('click')
  await flushPromises()
}

const asSaid = (name: string) => tool(name, { find: 'allow', drop: 'ask_alone' }[name] ?? 'ask')

async function opened(text: string, drafts: ReturnType<typeof json>[]) {
  const standIn = hubStandIn({
    'GET /api/v1/me': [
      json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1', administrator: true }),
    ],
    'GET /api/v1/mcp-servers': [
      json({
        configured: true,
        autonomy: 'read',
        teams: ['ops'],
        servers: [{ name: 'crm', on: true, teams: ['ops'], text }],
      }),
    ],
    'POST /api/v1/mcp-server-drafts': drafts,
    'PUT /api/v1/mcp-servers/crm': [json({ version: 2, new_version: true })],
  })
  vi.stubGlobal('fetch', standIn.fetch)
  await useSessionStore().load()
  const page = await mountSuspended(McpServersPage, { route: '/mcp-servers' })
  await vi.waitFor(() => expect(page.text()).toContain('Customers'))
  await press(page, 'Tools and teams of crm')
  return { standIn, page }
}

async function choose(page: VueWrapper, name: string) {
  const label = page.findAll('label[for]').find((one) => one.text() === name)!
  await page.get(`[id="${label.attributes('for')}"]`).trigger('click')
  await flushPromises()
}

async function save(page: VueWrapper) {
  const form = page.findAll('form').find((one) => one.text().includes('Does find'))!
  await form.trigger('submit')
  await flushPromises()
}

describe('reading the tools of a server again', () => {
  afterEach(() => {
    vi.unstubAllGlobals()
  })

  it('takes permission to show error text only from the published tool of the same name', async () => {
    const { standIn, page } = await opened(JSON.stringify(published), [
      json({ text: JSON.stringify(said) }),
    ])
    await press(page, 'Read the tools again')
    await vi.waitFor(() => expect(page.text()).toContain('Does send'))
    await choose(page, 'send')
    await save(page)
    const sent = standIn.to('PUT', '/api/v1/mcp-servers/crm')[0]!.body as { text: string }
    expect(JSON.parse(sent.text).tools).toStrictEqual([...published.tools, tool('send', 'ask')])
  })

  it.each([
    ['one unchanged refresh', 1, published],
    ['two refreshes with an unselected tool', 2, { ...published, tools: said.tools }],
  ])('keeps the published bytes after %s', async (_, times, discovered) => {
    const text = JSON.stringify(published, null, 4) + '\n'
    // The server says nothing of the flag, so a kept one ends up after the other fields.
    const early = {
      ...published,
      tools: published.tools.map((one) => {
        if (!('show_error_text' in one)) return one
        const { show_error_text, ...rest } = one
        return { show_error_text, ...rest }
      }),
    }
    const raw = times === 1 ? JSON.stringify(early, null, 4) + '\n' : text
    const plain = { ...discovered, tools: discovered.tools.map(({ name }) => asSaid(name)) }
    const reply = json({ text: JSON.stringify(plain) })
    const { standIn, page } = await opened(raw, Array(times).fill(reply))
    for (let read = 0; read < times; read++) {
      await press(page, 'Read the tools again')
    }
    await choose(page, 'Everybody in the company')
    await save(page)
    expect(standIn.to('PUT', '/api/v1/mcp-servers/crm')[0]!.body).toEqual({
      text: raw,
      teams: null,
    })
  })
})
