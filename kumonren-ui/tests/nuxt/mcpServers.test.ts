import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import McpServersPage from '~/pages/mcp-servers.vue'
import { useSessionStore } from '~/stores/session'
import { type Asked, hubStandIn, json, refused } from '../hubStandIn'

const tool = (name: string, mode: string) => ({
  name,
  description: `Does ${name}`,
  input_schema: { type: 'object' },
  output_schema: { type: 'string' },
  mode,
})
const text = {
  url: 'http://crm/mcp',
  protocol: '2026-07-28',
  key: 'shared',
  description: 'Customers',
  tools: [tool('find', 'allow'), tool('drop', 'ask_alone')],
}
const crm = {
  name: 'crm',
  on: true,
  teams: null,
  text: JSON.stringify(text),
  key_header: 'authorization',
}

const nothing = () => new Response(null, { status: 204 })

type Routes = Parameters<typeof hubStandIn>[0]

async function hub(more: Routes = {}, administrator = true) {
  const standIn = hubStandIn({
    'GET /api/v1/me': [
      json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1', administrator }),
    ],
    'GET /api/v1/mcp-servers': [
      json({ configured: true, autonomy: 'read', teams: ['ops'], servers: [crm] }),
    ],
    ...more,
  })
  vi.stubGlobal('fetch', standIn.fetch)
  await useSessionStore().load()
  return {
    standIn,
    changes: () => standIn.asked.filter((one) => one.method !== 'GET'),
  }
}

async function open(shows = 'Customers', route = '/mcp-servers') {
  const page = await mountSuspended(McpServersPage, { route })
  await vi.waitFor(() => expect(page.text()).toContain(shows))
  await flushPromises()
  return page
}

async function press(page: VueWrapper, label: string) {
  const named = page.find(`button[aria-label="${label}"]`)
  const button = named.exists()
    ? named
    : page.findAll('button').find((one) => one.text() === label)!
  await button.trigger('click')
  await flushPromises()
}

function field(page: VueWrapper, label: string) {
  const forId = page
    .findAll('label[for]')
    .find((one) => one.text() === label)
    ?.attributes('for')
  return page.get(`[id="${forId}"]`)
}

const ownAccount = 'Each person signs in there with their own account'
const onceKey = 'A key to read the tools once'
const previewToken = 'Bearer discovery-only'
const client = {
  authorization_endpoint: 'https://login.example/authorize',
  token_endpoint: 'https://login.example/token',
  client_id: 'made-for-us',
  scope: 'tools:read',
}
const mail = { ...text, url: 'https://mail/mcp' }
const discovery = { url: mail.url, header: 'authorization', value: previewToken }
const draftRoute = 'POST /api/v1/mcp-server-drafts'
const addRoute = 'PUT /api/v1/mcp-servers/mail'
const added = json({ version: 1, new_version: true })

// This provider has no dynamic registration and only lists tools with the exact token.
function manualPreview({ body }: Asked) {
  expect(body).not.toHaveProperty('name')
  expect(body).toHaveProperty('url', mail.url)
  if (body && typeof body === 'object' && 'header' in body && 'value' in body) {
    if (body.header === discovery.header && body.value === discovery.value)
      return json({ text: JSON.stringify(mail) })()
  }
  return json({ error: 'server_not_read', problem: 'discovery authorization required' }, 422)()
}

async function mailForm() {
  const page = await open()
  await page.get('input[placeholder="crm"]').setValue('mail')
  await page.get('input[placeholder="https://mcp.example/mcp"]').setValue(mail.url)
  return page
}

async function enterClient(page: VueWrapper) {
  await field(page, ownAccount).trigger('click')
  await field(page, 'Address where a person allows access').setValue(client.authorization_endpoint)
  await field(page, 'Address that gives tokens').setValue(client.token_endpoint)
  await field(page, 'Client id').setValue(client.client_id)
  await field(page, 'Scope').setValue(client.scope)
}

async function send(page: VueWrapper, button: string) {
  const form = page
    .findAll('form')
    .find((one) => one.findAll('button[type="submit"]').some((b) => b.text() === button))!
  await form.trigger('submit')
  await flushPromises()
}

describe('the page of tool servers', () => {
  afterEach(() => {
    vi.unstubAllGlobals()
  })

  it('shows somebody without the role nothing and asks for nothing', async () => {
    const { standIn } = await hub({}, false)
    const page = await open('Only an administrator')
    expect(page.text()).not.toContain('crm')
    expect(standIn.to('GET', '/api/v1/mcp-servers')).toHaveLength(0)
  })

  it('leaves reading a server from its address to an administrator', async () => {
    await hub({
      'GET /api/v1/me': [
        json({
          person: { id: 'p1', name: 'Ann' },
          form_key: 'key-1',
          administrator: false,
          operator: true,
        }),
      ],
    })
    const page = await open()
    expect(page.text()).not.toContain('Add a server')
    await press(page, 'Tools and teams of crm')
    expect(page.text()).not.toContain('Read the tools again')
    expect(page.text()).toContain('Save')
  })

  it('shows an auditor the servers without a way to change them', async () => {
    await hub(
      {
        'GET /api/v1/me': [
          json({
            person: { id: 'p1', name: 'Ann' },
            form_key: 'key-1',
            administrator: false,
            auditor: true,
          }),
        ],
      },
      false,
    )
    const page = await open()
    expect(page.text()).toContain('find, drop')
    expect(page.findAll('li button')).toHaveLength(0)
    expect(page.findAll('form')).toHaveLength(0)
  })

  it('shows a server without its key, and switches it off', async () => {
    const { changes } = await hub({ 'PUT /api/v1/mcp-servers/crm/on': [json({ on: false })] })
    const page = await open()
    expect(page.text()).toContain('2 tools. Everybody. A key is kept, sent in authorization.')
    await press(page, 'Switch off crm')
    expect(changes().map((one) => [one.path, one.body])).toEqual([
      ['/api/v1/mcp-servers/crm/on', { on: false }],
    ])
  })

  it('keeps a key, forgets it, and sends the same text when nothing was changed', async () => {
    const { standIn } = await hub({
      'PUT /api/v1/mcp-servers/crm/key': [nothing],
      'DELETE /api/v1/mcp-servers/crm/key': [nothing],
      'PUT /api/v1/mcp-servers/crm': [json({ version: 1, new_version: false })],
    })
    const page = await open()
    await press(page, 'Key of crm')
    await page.get('input[aria-label="Value of the key"]').setValue('Bearer k')
    await send(page, 'Keep the key')
    expect(standIn.to('PUT', '/api/v1/mcp-servers/crm/key')[0]!.body).toEqual({
      header: 'authorization',
      value: 'Bearer k',
    })
    await press(page, 'Key of crm')
    expect(
      (page.get('input[aria-label="Value of the key"]').element as HTMLInputElement).value,
    ).toBe('')
    await press(page, 'Forget the key')
    expect(standIn.to('DELETE', '/api/v1/mcp-servers/crm/key')).toHaveLength(1)
    await press(page, 'Tools and teams of crm')
    await send(page, 'Save')
    expect(standIn.to('PUT', '/api/v1/mcp-servers/crm')[0]!.body).toEqual({
      text: crm.text,
      teams: null,
    })
  })

  it('adds a server from what it says, with the chosen tools and its key', async () => {
    const { changes } = await hub({
      'POST /api/v1/mcp-server-drafts': [json({ text: JSON.stringify(text) })],
      'PUT /api/v1/mcp-servers/mail': [json({ version: 1, new_version: true })],
      'PUT /api/v1/mcp-servers/mail/key': [nothing],
    })
    const page = await open()
    await page.get('input[placeholder="crm"]').setValue('mail')
    await page.get('input[placeholder="https://mcp.example/mcp"]').setValue('http://mail/mcp')
    await page.get('input[aria-label="Key"]').setValue('Bearer k')
    await send(page, 'Read its tools')
    const boxes = page.findAll('button[role="checkbox"]')
    // The last one is the tool `drop`.
    await boxes.at(-1)!.trigger('click')
    await send(page, 'Add the server')
    const [read, published, key] = changes()
    expect(read!.body).toEqual({
      name: 'mail',
      url: 'http://mail/mcp',
      header: 'authorization',
      value: 'Bearer k',
    })
    const sent = published!.body as { text: string; teams: null }
    expect(sent.teams).toBeNull()
    expect(JSON.parse(sent.text).tools).toEqual([tool('find', 'allow')])
    expect(key!.body).toEqual({ header: 'authorization', value: 'Bearer k' })
  })

  it.each(['', 'typed-client-secret'])(
    'requires one-time authorization and saves only the typed client (secret: "%s")',
    async (secret) => {
      const { changes } = await hub({
        [draftRoute]: [manualPreview],
        [addRoute]: [added],
        ...(secret && { [`${addRoute}/key`]: [nothing] }),
      })
      const page = await mailForm()
      await enterClient(page)
      if (secret) await field(page, 'Client secret').setValue(secret)
      await send(page, 'Read its tools')
      expect(page.text()).toContain('The server gave no tools: discovery authorization required')
      expect(page.text()).not.toContain('Add the server')

      await field(page, onceKey).setValue(previewToken)
      await send(page, 'Read its tools')
      await send(page, 'Add the server')
      expect(changes().map(({ method, path, body }) => [`${method} ${path}`, body])).toEqual([
        [draftRoute, { url: mail.url }],
        [draftRoute, discovery],
        [addRoute, { text: JSON.stringify({ ...mail, key: client }), teams: null }],
        ...(secret ? [[`${addRoute}/key`, { header: 'client_secret', value: secret }]] : []),
      ])
      expect(field(page, onceKey).element).toHaveProperty('value', '')
      expect(field(page, 'Client secret').element).toHaveProperty('value', '')
    },
  )

  it('reads again after switching to a manual key, without carrying over the OAuth token or selection', async () => {
    const manual = { header: 'x-mail-key', value: 'shared-mail-key' }
    const { changes } = await hub({
      [draftRoute]: [manualPreview, json({ text: JSON.stringify(mail) })],
      [addRoute]: [added],
      [`${addRoute}/key`]: [nothing],
    })
    const page = await mailForm()
    await field(page, 'Key').setValue(manual.value)
    await field(page, 'Header of the key').setValue(manual.header)
    await enterClient(page)
    await field(page, onceKey).setValue(previewToken)
    await send(page, 'Read its tools')
    expect(page.text()).toContain('Add the server')
    await field(page, 'drop').trigger('click')

    await field(page, ownAccount).trigger('click')
    expect(page.text()).not.toContain('Add the server')
    expect(field(page, 'Key').element).toHaveProperty('value', manual.value)
    await send(page, 'Read its tools')
    await send(page, 'Add the server')
    expect(changes().map(({ method, path, body }) => [`${method} ${path}`, body])).toEqual([
      [draftRoute, discovery],
      [draftRoute, { name: 'mail', url: mail.url, ...manual }],
      [addRoute, { text: JSON.stringify(mail), teams: null }],
      [`${addRoute}/key`, manual],
    ])
    expect(field(page, 'Key').element).toHaveProperty('value', '')
    await field(page, ownAccount).trigger('click')
    expect(field(page, onceKey).element).toHaveProperty('value', '')
  })

  it('discards an in-flight OAuth preview after switching modes and back', async () => {
    const late = Promise.withResolvers<Response>()
    const { changes } = await hub({ [draftRoute]: [() => late.promise, manualPreview] })
    const page = await mailForm()
    await enterClient(page)
    await field(page, onceKey).setValue(previewToken)
    await send(page, 'Read its tools')
    expect(changes().map((one) => one.body)).toEqual([discovery])

    await field(page, ownAccount).trigger('click')
    await field(page, ownAccount).trigger('click')
    late.resolve(json({ text: JSON.stringify(mail) })())
    await flushPromises()
    expect(page.text()).not.toContain('Add the server')

    await send(page, 'Read its tools')
    expect(page.text()).toContain('Add the server')
  })

  it('leads to the sign-in of a server that asks each person for one', async () => {
    const { changes } = await hub({
      'POST /api/v1/mcp-server-drafts': [json({ sign_in: 'https://login.example/authorize?x=1' })],
    })
    const page = await mailForm()
    await send(page, 'Read its tools')
    const link = page.get('a[href="https://login.example/authorize?x=1"]')
    expect(link.text()).toBe('Sign in there')
    expect(changes()[0]!.body).toEqual({ name: 'mail', url: 'https://mail/mcp' })
  })

  it('shows the tools after the sign-in, and publishes them', async () => {
    const own = { ...text, key: { ...client, scope: '' } }
    const { changes } = await hub({
      'POST /api/v1/mcp-server-drafts/signed-in': [
        json({ name: 'mail', url: 'https://mail/mcp', text: JSON.stringify(own) }),
      ],
      'PUT /api/v1/mcp-servers/mail': [json({ version: 1, new_version: true })],
    })
    const page = await open('Customers', '/mcp-servers?sign_in=done')
    await vi.waitFor(() => expect(page.text()).toContain('Add the server'))
    await send(page, 'Add the server')
    const [read, published, ...more] = changes()
    expect(read!.path).toBe('/api/v1/mcp-server-drafts/signed-in')
    expect(JSON.parse((published!.body as { text: string }).text).key).toEqual(own.key)
    expect(more).toEqual([])
    expect(useRoute().query).toEqual({})
  })

  it('says when the sign-in did not go through', async () => {
    const { changes } = await hub()
    const page = await open('Customers', '/mcp-servers?sign_in=refused')
    await vi.waitFor(() => expect(page.text()).toContain('The sign-in did not go through.'))
    expect(changes()).toEqual([])
  })

  it('keeps a failed draft and translates its error when the language changes', async () => {
    await hub({
      'POST /api/v1/mcp-server-drafts': [refused('invalid_header', 422)],
    })
    const page = await open()
    const { $i18n } = useNuxtApp()
    const previous = $i18n.locale.value
    try {
      const name = page.get('input[placeholder="crm"]')
      await name.setValue('mail')
      await page.get('input[placeholder="https://mcp.example/mcp"]').setValue('https://mail/mcp')
      await send(page, 'Read its tools')
      expect(page.text()).toContain('This header cannot carry a key.')
      $i18n.locale.value = 'ru'
      await flushPromises()
      expect(page.text()).toContain('Нельзя передавать ключ в этом заголовке.')
      expect(page.text()).toContain('2 инструмента.')
      expect((name.element as HTMLInputElement).value).toBe('mail')
    } finally {
      $i18n.locale.value = previous
      page.unmount()
    }
  })

  it('says why a server gave no tools', async () => {
    await hub({
      'POST /api/v1/mcp-server-drafts': [
        json({ error: 'server_not_read', problem: 'no connection to the server' }, 422),
      ],
      'PUT /api/v1/mcp-servers/crm/on': [refused('mcp_off', 409)],
    })
    const page = await open()
    await page.get('input[placeholder="crm"]').setValue('mail')
    await page.get('input[placeholder="https://mcp.example/mcp"]').setValue('http://mail/mcp')
    await send(page, 'Read its tools')
    expect(page.text()).toContain('The server gave no tools: no connection to the server')
    await press(page, 'Switch off crm')
    expect(page.text()).toContain('This installation runs no tool servers.')
  })
})
